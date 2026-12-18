import Cocoa

final class ControlShortcut {
    private var gesture = ControlGesture()
    private var timer: Timer?
    private var monitor: Any?
    private var local: Any?
    private weak var owner: Koe?

    func install(for owner: Koe) {
        self.owner = owner
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        monitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] in self?.receive($0) }
        local = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.receive(event)
            return event
        }
    }

    func reset() {
        timer?.invalidate()
        timer = nil
        gesture = ControlGesture()
    }

    private func receive(_ event: NSEvent) {
        // Our own Unicode injection must not interrupt a double tap while dictating.
        if event.type == .keyDown, event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) { return }
        if event.type == .keyDown, let owner, owner.capture != nil || !owner.ready {
            switch DictationKey(event.keyCode, modifiers:event.modifierFlags) {
            case .escape: owner.escape()
            case .inputSource: owner.manualSourceSelection()
            case .enter: owner.manualInput(enter:true)
            case .edit: owner.manualInput(enter:false)
            case .ignore: break
            }
        }
        guard event.type == .flagsChanged, event.keyCode == 59 || event.keyCode == 62 else {
            process(.other, at: event.timestamp)
            return
        }
        let flags = event.modifierFlags
        if !flags.contains(.control) {
            process(.up, at: event.timestamp)
        } else if flags.intersection([.shift, .command, .option, .function]).isEmpty {
            process(.down, at: event.timestamp)
        } else {
            process(.other, at: event.timestamp)
        }
    }

    private func process(_ input: ControlGesture.Input, at time: TimeInterval) {
        guard let owner, owner.ready else { reset(); return }
        timer?.invalidate()
        timer = nil
        let count = input == .other ? 0 : CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown)
        switch gesture.handle(input, at: time, recording: owner.capture != nil, keyCount: count) {
        case .none: break
        case .schedule:
            // Allow Ctrl+key chords to cancel before opening the microphone.
            let timer = Timer(timeInterval: ControlGesture.holdDuration, repeats: false) { [weak self] _ in
                self?.process(.arm, at: ProcessInfo.processInfo.systemUptime)
            }
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        case .start:
            if owner.capture == nil { owner.toggleRecording() }
        case .stop:
            if owner.capture != nil { owner.toggleRecording() }
        }
    }

    deinit {
        timer?.invalidate()
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let local { NSEvent.removeMonitor(local) }
    }
}

import Cocoa
import Carbon

// One pending plain Return at a time. AX verification happens outside the tap.
final class LiveReturn {
    private var tap: CFMachPort?
    private var pid: pid_t?
    private var key = TerminalReturn()
    var pending: Bool { key.pending }
    var token: SubmissionToken? { key.id }
    var onReturn: ((SubmissionToken) -> Void)?
    var onCancel: (() -> Void)?
    var canBegin: (() -> Bool)?

    func listen(_ target: pid_t) -> Bool {
        if pid == target, let tap, CFMachPortIsValid(tap), CGEvent.tapIsEnabled(tap:tap) { return true }
        stop()
        let mask = [CGEventType.keyDown, .leftMouseDown, .rightMouseDown].reduce(CGEventMask(0)) {
            $0 | (CGEventMask(1) << $1.rawValue)
        }
        guard let port = CGEvent.tapCreateForPid(pid:target, place:.headInsertEventTap,
            options:.defaultTap, eventsOfInterest:mask, callback:{ _, type, event, context in
                let listener = Unmanaged<LiveReturn>.fromOpaque(context!).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    listener.invalidate()
                } else if listener.handle(type,event) { return nil }
                return Unmanaged.passUnretained(event)
            }, userInfo:Unmanaged.passUnretained(self).toOpaque()) else { return false }
        tap = port
        pid = target
        CFRunLoopAddSource(CFRunLoopGetMain(),CFMachPortCreateRunLoopSource(nil,port,0),.commonModes)
        return true
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        guard event.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()) else { return false }
        let plain = type == .keyDown && TerminalReturn.matches(event.getIntegerValueField(.keyboardEventKeycode),flags:event.flags)
        return receive(plain:plain,repeating:event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
    }

    func receive(plain: Bool, repeating: Bool) -> Bool {
        guard plain else { invalidate(); return false }
        if pending { return true }
        guard canBegin?() == true else { return false }
        if repeating { return true }
        guard key.begin(repeating:false), let id = token else { return true }
        onReturn?(id)
        return true
    }

    private func invalidate() {
        guard key.take() else { return }
        onCancel?()
    }
    func take(_ id: SubmissionToken) -> Bool { key.id === id && key.take() }
    func stop() {
        _ = key.take()
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        pid = nil
    }
    deinit { stop() }
}

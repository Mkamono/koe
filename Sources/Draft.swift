import Cocoa

private final class DraftPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    private static let positionKey = "draftPosition"

    func savePosition(on screen: NSScreen) {
        let position = DraftPosition(display:screen.draftDisplay, frame:frame, visible:screen.visibleFrame)
        setFrameOrigin(position.origin(size:frame.size, visible:screen.visibleFrame))
        if let data = try? JSONEncoder().encode(position) {
            UserDefaults.standard.set(data, forKey:Self.positionKey)
        }
    }

    @objc func place(_ notification: Notification? = nil) {
        let data = UserDefaults.standard.data(forKey:Self.positionKey)
        let saved = data.flatMap { try? JSONDecoder().decode(DraftPosition.self, from:$0) }
        guard let screen = NSScreen.screens.first(where:{ $0.draftDisplay == saved?.display })
                ?? NSScreen.screens.first(where:{ $0.frame.contains(NSEvent.mouseLocation) })
                ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        let origin = saved?.origin(size:frame.size, visible:area)
            ?? NSPoint(x:area.midX-frame.width/2, y:area.minY+78)
        setFrameOrigin(origin)
    }
}

private extension NSScreen {
    var draftDisplay: String {
        guard let id = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return "" }
        return CFUUIDCreateString(nil, uuid) as String
    }
}

// Only the header receives drags. Do not take keyboard focus from Terminal.
private final class DraftHeader: NSView {
    private var offset: NSPoint?
    private var moved = false
    override var needsPanelToBecomeKey: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        moved = false
        offset = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let offset else { return }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        moved = true
        window.setFrameOrigin(NSPoint(x:point.x-offset.x, y:point.y-offset.y))
    }

    override func mouseUp(with event: NSEvent) {
        defer { offset = nil }
        guard let window = window as? DraftPanel, moved,
              let screen = window.screen ?? NSScreen.main else { return }
        window.savePosition(on:screen)
    }
}

// A nonactivating panel keeps the original app frontmost while the user speaks.
final class Draft: NSObject {
    private let panel = DraftPanel(contentRect:NSRect(x:0,y:0,width:410,height:148),
                                   styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    private let title = NSTextField(labelWithString:"")
    private let editor = NSTextView()
    private let button = NSButton()
    private var timer: Timer?
    private var candidate: Insertion?
    private var completed = false
    var allowSelection = true
    var onDestination: ((Insertion,String,Bool)->Void)?
    var onTerminalReturn: ((SubmissionToken) -> Void)?
    private var terminalTap: CFMachPort?
    private var terminalPID: pid_t?
    private var submission = TerminalReturn()
    private var submitting: Insertion?
    var onStop: (()->Void)?
    var onDiscard: (()->Void)?
    var value: String { editor.string }

    override init() {
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        let view = NSVisualEffectView(frame:panel.contentView!.bounds)
        view.material = .popover
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = 14
        view.layer?.masksToBounds = true
        panel.contentView = view
        let mark = NSImageView(frame:NSRect(x:16,y:113,width:18,height:18))
        mark.image = MenuIcon.idle.image
        mark.contentTintColor = .systemBlue
        view.addSubview(mark)
        title.frame = NSRect(x:41,y:111,width:288,height:22)
        title.font = .systemFont(ofSize:12,weight:.medium)
        view.addSubview(title)
        let header = DraftHeader(frame:NSRect(x:0,y:102,width:330,height:46))
        header.toolTip = "ドラッグして下書きを移動"
        view.addSubview(header)
        NotificationCenter.default.addObserver(panel, selector:#selector(DraftPanel.place(_:)),
            name:NSApplication.didChangeScreenParametersNotification, object:nil)
        button.frame = NSRect(x:333,y:108,width:66,height:28)
        button.bezelStyle = .rounded
        button.target = self
        button.action = #selector(action)
        view.addSubview(button)
        let scroll = NSScrollView(frame:NSRect(x:12,y:12,width:386,height:90))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 8
        scroll.layer?.backgroundColor = NSColor.gray.withAlphaComponent(0.10).cgColor
        editor.frame = scroll.contentView.bounds
        editor.autoresizingMask = [.width]
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.textContainer?.widthTracksTextView = true
        editor.textContainerInset = NSSize(width:6,height:8)
        editor.isRichText = false
        editor.drawsBackground = false
        editor.font = .systemFont(ofSize:16)
        editor.isAutomaticTextReplacementEnabled = false
        editor.setAccessibilityLabel("Koe の下書き")
        scroll.documentView = editor
        view.addSubview(scroll)
    }

    func start() {
        completed = false
        editor.string = ""
        editor.isEditable = false
        title.stringValue = "音声入力中　入力欄を選ぶと転記します"
        button.title = "停止"
        panel.place()
        panel.orderFrontRegardless()
        checkFocus()
        timer = Timer.scheduledTimer(withTimeInterval:0.15,repeats:true) { [weak self] _ in self?.checkFocus() }
    }

    func update(_ text:String) {
        editor.string = text
        editor.scrollToEndOfDocument(nil)
    }

    func finishing() {
        stopListening()
        title.stringValue = "確定中…"
        button.isEnabled = false
        candidate = nil
    }

    func finish(_ text:String) {
        stopListening()
        update(text)
        completed = true
        editor.isEditable = true
        button.isEnabled = true
        title.stringValue = "次の入力欄に転記します　編集できます"
        button.title = "破棄"
    }

    // Recovery must not send text to whichever app happens to gain focus.
    func recover(fallback: String = "") {
        timer?.invalidate()
        timer = nil
        finish(value.isEmpty ? fallback : value)
        title.stringValue = "認識停止　編集・コピーできます"
    }

    @objc private func action() {
        if completed { dismiss(); onDiscard?() }
        else { onStop?() }
    }

    // Only intercept plain Return in Terminal while this recording draft is visible.
    private func stopListening() {
        if let terminalTap { CFMachPortInvalidate(terminalTap) }
        terminalTap = nil
        terminalPID = nil
        cancelSubmission()
    }

    private func cancelSubmission() {
        _ = submission.take()
        submitting = nil
    }

    private func listen(_ pid: pid_t) -> Bool {
        if terminalPID == pid, let terminalTap, CFMachPortIsValid(terminalTap) { return true }
        stopListening()
        guard let tap = CGEvent.tapCreateForPid(pid:pid, place:.headInsertEventTap,
            options:.defaultTap, eventsOfInterest:1 << CGEventType.keyDown.rawValue,
            callback:{ _,type,event,context in
                let draft = Unmanaged<Draft>.fromOpaque(context!).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    draft.stopListening()
                } else if type == .keyDown && draft.handleKey(event) { return nil }
                return Unmanaged.passUnretained(event)
            }, userInfo:Unmanaged.passUnretained(self).toOpaque()) else { return false }
        terminalPID = pid
        terminalTap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil,tap,0), .commonModes)
        return true
    }

    private func handleKey(_ event: CGEvent) -> Bool {
        guard event.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()),
              let pid = terminalPID, !panel.isKeyWindow, !completed, button.isEnabled,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        guard TerminalReturn.matches(event.getIntegerValueField(.keyboardEventKeycode), flags:event.flags) else {
            cancelSubmission()
            return false
        }
        let text = value
        guard submission.begin(text, repeating:event.getIntegerValueField(.keyboardEventAutorepeat) != 0),
              let id = submission.id else { return true }
        // Never wait for AX or post keyboard events inside the event tap.
        let original = candidate
        DispatchQueue.main.async { [weak self] in
            guard let self, self.submission.id === id, self.terminalPID == pid else { return }
            guard let target = original, target.mode == .terminal, target.pid == pid,
                  !self.panel.isKeyWindow, !target.hasSelection, target.stillFocused else {
                self.cancelSubmission()
                self.title.stringValue = "送信保留　入力先と下書きを確認してください"
                return
            }
            self.submitting = target
            self.candidate = nil
            self.title.stringValue = "音声を確定して送信中…"
            self.onTerminalReturn?(id)
        }
        return true
    }

    func submitFinal(_ id: SubmissionToken, text: String?, completion: @escaping (Bool) -> Void) {
        guard submission.id === id else { completion(false); return }
        guard let text, let target = submitting, !panel.isKeyWindow,
              target.stillFocused, !target.hasSelection else {
            cancelSubmission()
            completion(false)
            return
        }
        let payload = target.mode.payload(text)
        guard !payload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            cancelSubmission()
            completion(false)
            return
        }
        target.update(payload, final:true) { [weak self] in
            completion(self?.completeSubmission(target, text:payload) == true)
        }
    }

    private func completeSubmission(_ target: Insertion, text: String) -> Bool {
        guard submitting === target, submission.take() else { return false }
        submitting = nil
        return !panel.isKeyWindow && target.submitVerified(text)
    }

    private func checkFocus() {
        guard button.isEnabled, !panel.isKeyWindow, AXIsProcessTrusted(),
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid(),
              !value.isEmpty || !completed else {candidate = nil; stopListening(); return}
        if !completed {
            let mode = InputMode(bundleID:NSRunningApplication(processIdentifier:pid)?.bundleIdentifier)
            if mode == .terminal {
                let listening = listen(pid)
                if let submitting, !submitting.updating, !submitting.stillFocused {
                    cancelSubmission()
                }
                if !submission.pending {
                    candidate = listening ? Insertion(pid) : nil
                    title.stringValue = listening && candidate?.hasDestination == true && candidate?.hasSelection == false
                        ? "音声入力中　Enter で送信・停止で転記" : "音声入力中　停止後にターミナルへ入力"
                }
                return
            }
            if terminalPID != nil { candidate = nil; stopListening() }
            title.stringValue = "音声入力中　入力欄を選ぶと転記します"
        }
        if let target = candidate, target.pid == pid, target.stillFocused {
            let text = value
            dismiss()
            onDestination?(target,text,completed)
        } else {
            let target = Insertion(pid)
            candidate = target.hasDestination && (!target.hasSelection || (allowSelection && target.mode == .live)) ? target : nil
        }
    }

    func dismiss() {
        stopListening()
        timer?.invalidate()
        timer = nil
        candidate = nil
        panel.orderOut(nil)
    }
    deinit { stopListening(); timer?.invalidate() }
}

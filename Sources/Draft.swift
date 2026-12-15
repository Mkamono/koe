import Cocoa

private final class DraftPanel: NSPanel {
    override var canBecomeKey: Bool { true }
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
        if let frame = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x:frame.midX-panel.frame.width/2,y:frame.minY+78))
        }
        panel.orderFrontRegardless()
        timer = Timer.scheduledTimer(withTimeInterval:0.15,repeats:true) { [weak self] _ in self?.checkFocus() }
    }

    func update(_ text:String) {
        editor.string = text
        editor.scrollToEndOfDocument(nil)
    }

    func finishing() {
        title.stringValue = "確定中…"
        button.isEnabled = false
        candidate = nil
    }

    func finish(_ text:String) {
        update(text)
        completed = true
        editor.isEditable = true
        button.isEnabled = true
        title.stringValue = "次の入力欄に転記します　編集できます"
        button.title = "破棄"
    }

    @objc private func action() {
        if completed { dismiss(); onDiscard?() }
        else { onStop?() }
    }

    private func checkFocus() {
        guard button.isEnabled, !panel.isKeyWindow, AXIsProcessTrusted(),
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid(),
              !value.isEmpty || !completed else {candidate = nil;return}
        if !completed {
            let mode = InputMode(bundleID:NSRunningApplication(processIdentifier:pid)?.bundleIdentifier)
            title.stringValue = mode == .terminal ? "音声入力中　停止後にターミナルへ入力" : "音声入力中　入力欄を選ぶと転記します"
            if mode == .terminal { candidate = nil; return }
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
        timer?.invalidate()
        timer = nil
        candidate = nil
        panel.orderOut(nil)
    }
    deinit { timer?.invalidate() }
}

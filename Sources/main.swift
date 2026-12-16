import Cocoa
import Carbon
import AVFoundation

final class Capture {
    let engine = AVAudioEngine()
    let lock = NSLock()
    private var segments = Segments()
    private var rms:Float = 0
    func meterLevel() -> CGFloat {
        lock.lock()
        let level = rms
        rms = 0
        lock.unlock()
        return CGFloat(max(0,min(1,(20*log10(max(level,0.00001))+55)/40)))
    }
    var rate: UInt32 = 0
    func start() throws {
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate >= 8000, format.channelCount > 0,
              format.commonFormat == .pcmFormatFloat32, !format.isInterleaved else { throw CocoaError(.fileReadUnknown) }
        rate = UInt32(format.sampleRate)
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer,_ in
            guard let self, let samples = buffer.floatChannelData else { return }
            let n = Int(buffer.frameLength)
            guard n > 0 else {return}
            var sum:Float = 0
            for i in 0..<n { sum += samples[0][i]*samples[0][i] }
            self.lock.lock()
            defer { self.lock.unlock() }
            let level = sqrt(sum/Float(n))
            self.rms = max(self.rms,level)
            self.segments.append(UnsafeBufferPointer(start:samples[0],count:n),rms:level,rate:Int(self.rate))
        }
        try engine.start()
    }
    func finish() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
    }
    func boundary() {
        lock.lock()
        segments.boundary()
        lock.unlock()
    }
    func next(stopping:Bool,preview:Bool) -> Segments.Request? {
        lock.lock()
        defer { lock.unlock() }
        return segments.next(rate:rate,stopping:stopping,preview:preview)
    }
}

final class Koe: NSObject, NSApplicationDelegate {
    let status = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
    let indicator = Indicator()
    let info = NSMenuItem()
    let worker = Process(), input = Pipe(), output = Pipe()
    let controlShortcut = ControlShortcut()
    var hotkey: EventHotKeyRef?
    var capture: Capture?
    var preview: Timer?
    var insertion: Insertion?
    var draft: Draft?
    var inFlight: Segments.Kind?
    private var flow = DictationFlow()
    private var watch: Timer?
    private var lostAt: TimeInterval?
    private var resumeAt: TimeInterval = 0
    private var escaped = false
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private let recover = NSMenuItem(title:"保留した下書きをコピー",action:#selector(copyRecovery),keyEquivalent:"")
    private let discard = NSMenuItem(title:"保留した下書きを破棄",action:#selector(discardRecovery),keyEquivalent:"")

    private func refreshRecovery() {
        recover.isHidden = flow.recovery.isEmpty
        discard.isHidden = flow.recovery.isEmpty
    }
    @objc private func copyRecovery() {
        guard !flow.recovery.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(flow.recovery,forType:.string)
    }
    @objc private func discardRecovery() {
        flow.clearRecovery()
        refreshRecovery()
    }
    private func preserved(_ text: String) {
        flow.preserve(text)
        refreshRecovery()
    }

    private func startWatching() {
        watch?.invalidate()
        let timer = Timer(timeInterval:0.10,repeats:true) { [weak self] _ in self?.checkDestination() }
        watch = timer
        RunLoop.main.add(timer,forMode:.common)
    }

    private func split(transfer: Bool) {
        guard let capture else { return }
        flow.cut(written:insertion?.written ?? "", uncertain:insertion?.unverified ?? false, transfer:transfer)
        capture.boundary()
        insertion?.cancel()
        insertion = nil
        lostAt = nil
        indicator.hide()
        pump()
    }

    func manualSourceSelection() { inputSource.relinquish() }

    func manualInput(enter: Bool) {
        guard draft == nil, !escaped else { return }
        // Enter can arrive while the last correction is already being animated.
        guard capture != nil else {
            if !ready, let session = insertion {
                session.cancel()
                insertion = nil
                preserveFinal(last, session)
            }
            return
        }
        if ready {
            if insertion != nil || enter { split(transfer:false) }
            resumeAt = now + 0.30
        } else {
            // The final packet may already be in flight. Do not queue behind it.
            escaped = true
            insertion?.cancel()
        }
    }

    func escape() {
        guard capture != nil else { manualInput(enter:false); return }
        escaped = true
        insertion?.cancel()
        if ready { toggle() }
    }

    private func checkDestination() {
        guard ready, capture != nil, draft == nil, !escaped, now >= resumeAt else {return}
        if let session = insertion {
            if session.updating { return }
            if session.stillFocused {
                if lostAt != nil {
                    lostAt = nil
                    if !flow.visible.isEmpty { previewText(flow.visible) }
                }
                return
            }
            if lostAt == nil { lostAt = now }
            guard now - (lostAt ?? now) >= 0.30 else { return }
            split(transfer:true)
        }
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           pid != getpid(), AXIsProcessTrusted(), !IsSecureEventInputEnabled() {
            let target = Insertion(pid)
            if target.hasDestination && target.mode == .live && !target.hasSelection {
                attach(target)
                if !flow.visible.isEmpty { previewText(flow.visible) }
                return
            }
        }
        openDraft(continuing:true)
        draft?.update(flow.visible)
        show("下書きに録音中", .recording)
    }

    private func attach(_ target: Insertion) {
        insertion = target
        lostAt = nil
        indicator.start(pid:target.pid) { [weak recording = capture] in recording?.meterLevel() ?? 0 }
        show("録音中・Control 1回で停止", .recording)
    }

    private func preserveFinal(_ text: String, _ session: Insertion?) {
        let written = session?.written ?? ""
        let tail = session?.unverified == true || !text.hasPrefix(written)
            ? text : String(text.dropFirst(written.count))
        preserved(tail)
        ready = worker.isRunning
        show(flow.recovery.isEmpty ? "録音を終了しました" : "保留した下書きをコピーできます")
    }


    let writer = DispatchQueue(label:"koe.audio")
    var permissions:String {
        let ax = AXIsProcessTrusted() ? "入力可" : "入力権限なし"
        let mic = AVCaptureDevice.authorizationStatus(for:.audio) == .authorized ? "マイク可" : "マイク未許可"
        return ax + "・" + mic
    }
    private let inputSource = DictationInputSource()
    // Recording stops before the recognizer and the final keystrokes finish.
    var ready = false {
        didSet {
            if ready && capture == nil { inputSource.finish() }
        }
    }
    var last = ""
    var context = Data("[]".utf8)
    let scanner = DispatchQueue(label:"koe.context",qos:.userInitiated)
    let contextMenu = NSMenuItem(title:"画面の英単語とアプリ名で補正",action:#selector(toggleContext),keyEquivalent:"")
    @objc func toggleContext() {
        contextMenu.state = contextMenu.state == .on ? .off : .on
        UserDefaults.standard.set(contextMenu.state == .off,forKey:"disableContext")
        context = Data("[]".utf8)
    }
    func show(_ message:String, _ icon:MenuIcon = .idle) {
        if ready && capture == nil { indicator.hide() }
        info.title = message
        status.button?.image = icon.image
        status.button?.setAccessibilityLabel("Koe")
        status.button?.setAccessibilityValue(message)
        status.button?.toolTip = message
    }
    @objc private func prepareBrowser(_ notification: Notification?) {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier == "com.vivaldi.Vivaldi", AXIsProcessTrusted(),
              focused(app.processIdentifier) == nil else { return }
        Insertion.prepare(app)
    }
    func applicationDidFinishLaunching(_ note:Notification) {
        // Warm up Vivaldi before short dictations. Draft polling covers
        // recording immediately after activation and late permission grants.
        NSWorkspace.shared.notificationCenter.addObserver(self, selector:#selector(prepareBrowser(_:)),
            name:NSWorkspace.didActivateApplicationNotification, object:nil)
        prepareBrowser(nil)
        let menu = NSMenu()
        menu.addItem(info)
        for (name,action) in [("開始 ⌃×2・停止 ⌃×1 ／ ⌃⌥V",#selector(toggle)),("直前の結果をコピー",#selector(copyLast)),("入力権限を確認",#selector(access)),("終了",#selector(quit))] {
            menu.addItem(withTitle:name, action:action, keyEquivalent:"").target = self
        }
        for item in [recover,discard] {
            item.target = self
            menu.insertItem(item,at:menu.items.count-1)
        }
        refreshRecovery()
        contextMenu.target = self
        contextMenu.state = UserDefaults.standard.bool(forKey:"disableContext") ? .off : .on
        menu.insertItem(contextMenu,at:3)
        status.menu = menu
        show("モデルを読み込み中")
        var spec = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _,_,_ in
            DispatchQueue.main.async { koe.toggle() }
            return noErr
        },1,&spec,nil,nil)
        let result = RegisterEventHotKey(UInt32(kVK_ANSI_V),UInt32(controlKey | optionKey),EventHotKeyID(signature:0x4b6f6521,id:1),GetApplicationEventTarget(),0,&hotkey)
        if result != noErr { menu.item(at:1)?.title = "開始 ⌃×2・停止 ⌃×1" }
        controlShortcut.install(for: self)
        worker.executableURL = URL(fileURLWithPath:"/bin/bash")
        worker.arguments = [Bundle.main.path(forResource:"run",ofType:"sh")!]
        worker.standardInput = input
        worker.standardOutput = output
        worker.terminationHandler = { _ in DispatchQueue.main.async {
            self.indicator.hide()
            self.preview?.invalidate()
            self.watch?.invalidate()
            self.insertion?.cancel()
            self.draft?.dismiss()
            self.draft = nil
            self.inputSource.finish()
            self.capture?.engine.stop()
            self.capture = nil
            self.ready = false
            self.show("認識エンジン停止。再起動してください", .error)
        }}
        do { try worker.run() } catch { show("起動できません", .error); return }
        DispatchQueue.global().async {
            var pending = Data()
            while true {
                let chunk = self.output.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                pending.append(chunk)
                while let end = pending.firstIndex(of:10) {
                    let line = pending.prefix(upTo:end)
                    if let obj = try? JSONSerialization.jsonObject(with:line) as? [String:Any] {
                        DispatchQueue.main.async { self.receive(obj) }
                    }
                    pending.removeSubrange(...end)
                }
            }
        }
    }
    @objc func access() {
        let ok = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt":true] as CFDictionary)
        if ready && capture == nil { show(ok ? "入力権限あり" : "アクセシビリティを許可してください", ok ? .idle : .error) }
    }
    @objc func toggle() {
        controlShortcut.reset()
        toggleRecording()
    }
    func toggleRecording() {
        guard ready else { return }
        if let capture {
            ready = false
            if let draft { draft.finishing() } else { indicator.finish() }
            show("認識中")
            watch?.invalidate()
            preview?.invalidate()
            capture.finish()
            pump()
            return
        }
        if draft != nil {
            show("下書きを転記するか破棄してください")
            return
        }
        guard AVCaptureDevice.authorizationStatus(for:.audio) == .authorized else {
            AVCaptureDevice.requestAccess(for:.audio) { ok in
                DispatchQueue.main.async { self.show(ok ? "もう一度 Control 2回で録音" : "マイク権限が必要です", ok ? .idle : .error) }
            }
            return
        }
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        insertion = AXIsProcessTrusted() ? pid.map(Insertion.init) : nil
        if IsSecureEventInputEnabled() || insertion?.stopped == true { insertion = nil; show("保護された入力欄です"); return }
        let recording = Capture()
        do { try recording.start() } catch { show("マイクを開始できません", .error); return }
        capture = recording
        inputSource.begin()
        context = Data("[]".utf8)
        if contextMenu.state == .on, let pid, let insertion {
            let terminal = insertion.mode == .terminal
            let pane = terminal ? focused(pid) : nil
            scanner.async { [weak recording] in
                let terms = terminal ? Context.terminal(pid,pane:pane) : Context.scan(pid)
                DispatchQueue.main.async {
                    guard let recording, self.capture === recording, self.contextMenu.state == .on,
                          let data = try? JSONEncoder().encode(terms) else {return}
                    self.context = data
                }
            }
        }
        if insertion?.hasDestination == true && insertion?.mode == .live {
            indicator.start(pid:insertion?.pid) { [weak recording] in recording?.meterLevel() ?? 0 }
        } else {
            insertion = nil
            openDraft()
        }
        flow.restart()
        last = ""
        escaped = false
        lostAt = nil
        resumeAt = 0
        startWatching()
        show(draft != nil ? "下書きに録音中" : "録音中・Control 1回で停止", .recording)
        let tick = Timer(timeInterval:0.45,repeats:true) { [weak self] _ in self?.pump() }
        preview = tick
        RunLoop.main.add(tick,forMode:.common)
    }

    // One response at a time. On stop drain all completed segments before the tail.
    func pump() {
        guard inFlight == nil, let request = capture?.next(stopping:!ready,preview:true) else { return }
        inFlight = request.kind
        var packet = Data(request.packet.prefix(8))
        let context = contextMenu.state == .on ? self.context : Data("null".utf8)
        var count = UInt32(context.count)
        withUnsafeBytes(of:&count) {packet.append(contentsOf:$0)}
        packet.append(context)
        packet.append(request.packet.dropFirst(8))
        // A zero-rate control frame clears the worker's candidate cache after the final result.
        if request.kind == .final {
            packet.append([UInt32(0), 0, 2].withUnsafeBytes { Data($0) })
            packet.append(Data("[]".utf8))
        }
        send(packet)
    }
    func send(_ packet:Data) {
        writer.async {
            do { try self.input.fileHandleForWriting.write(contentsOf:packet) }
            catch { DispatchQueue.main.async { self.indicator.hide(); self.show("認識エンジンとの通信失敗", .error) } }
        }
    }
    func receive(_ obj:[String:Any]) {
        if let message = obj["setup"] as? String {show(message);return}
        if obj["ready"] != nil {
            ready = true
            show("Control 2回で録音・" + permissions,AXIsProcessTrusted() && AVCaptureDevice.authorizationStatus(for:.audio) != .denied ? .idle : .error)
            return
        }
        guard let kind = inFlight else {return}
        inFlight = nil
        let fragment = obj["text"] as? String
        let result = flow.accept(kind,fragment)
        refreshRecovery()
        if let result = flow.terminalResult {
            let text = ready && !escaped ? result.text : nil
            let finished: (Bool) -> Void = { [weak self] sent in
                guard let self else { return }
                if !sent {
                    if let text = result.text { self.preserved(text) }
                    self.show("未送信・保留した下書きを確認してください", .error)
                } else {
                    self.show("送信しました・録音中", .recording)
                }
            }
            if let draft { draft.submitFinal(result.id, text:text, completion:finished) }
            else { finished(false) }
        }
        if kind != .final {
            if ready, !flow.failed, let result, !result.isEmpty { previewText(result) }
            if !ready || kind != .preview || flow.awaitingBoundary { pump() }
            return
        }
        capture = nil
        context = Data("[]".utf8)
        let text = result ?? ""
        if !text.isEmpty { last = text }
        if escaped || flow.failed {
            draft?.dismiss()
            draft = nil
            preserveFinal(text,insertion)
            insertion = nil
            if flow.failed { show("一部の認識に失敗・辞書を確認", .error) }
            return
        }
        if draft == nil && insertion == nil && !text.isEmpty { openDraft(continuing:true) }
        if let draft {
            ready = true
            if text.isEmpty {
                draft.dismiss()
                self.draft = nil
                show(flow.recovery.isEmpty ? "録音を終了しました" : "保留した下書きをコピーできます")
            } else {
                draft.finish(text)
                show("下書き・入力欄を選ぶと転記します")
            }
            return
        }
        guard let session = insertion else { preserveFinal(text,nil); return }
        if !session.updating, !session.stillFocused, !session.unverified, text.hasPrefix(session.written) {
            let tail = String(text.dropFirst(session.written.count))
            insertion = nil
            session.cancel()
            ready = true
            if !tail.isEmpty {
                openDraft(continuing:true)
                draft?.finish(tail)
                show("下書き・入力欄を選ぶと転記します")
            } else { show("録音を終了しました") }
            return
        }
        finishInsertion(text)
    }

    private func previewText(_ text:String) {
        if let draft { draft.update(text) }
        else if let session = insertion, lostAt == nil {
            if session.updating || session.stillFocused {
                session.update(text,final:false) {}
            } else { checkDestination() }
        }
    }

    private func openDraft(continuing: Bool = false) {
        let panel = Draft()
        panel.allowSelection = !continuing
        draft = panel
        panel.onTerminalReturn = { [weak self, weak panel] id in
            guard let self, let panel, self.draft === panel, self.ready,
                  !self.escaped, let capture = self.capture else { return }
            self.flow.submitTerminal(id)
            capture.boundary()
            panel.update("")
            self.pump()
        }
        panel.onStop = { [weak self] in self?.toggle() }
        panel.onDiscard = { [weak self] in
            self?.draft = nil
            self?.last = ""
            self?.show("下書きを破棄しました")
        }
        panel.onDestination = { [weak self] target,text,completed in
            guard let self else {return}
            self.draft = nil
            self.insertion = target
            if completed {
                self.inputSource.begin()
                self.ready = false
                self.last = text
                self.finishInsertion(text)
            } else if self.capture != nil {
                self.attach(target)
                if !text.isEmpty { target.update(text,final:false) {} }
            }
        }
        panel.start()
    }

    private func finishInsertion(_ text:String) {
        guard let session = insertion else {
            ready = true
            show("入力権限なし・結果をコピーできます", .error)
            return
        }
        let text = session.mode.payload(text)
        session.update(text,final:true) {
            guard self.insertion === session else { return }
            self.insertion = nil
            self.ready = self.worker.isRunning
            if session.stopped || session.written != text {
                self.preserveFinal(text,session)
            } else if !self.flow.recovery.isEmpty {
                self.show("保留した下書きをコピーできます")
            } else if text.isEmpty {
                self.show("録音を終了しました")
            } else { self.show("入力しました") }
        }
    }
    @objc func copyLast() {
        let last = draft?.value ?? self.last
        guard !last.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(last,forType:.string)
    }
    @objc func quit() { NSApp.terminate(nil) }
    func applicationWillTerminate(_ note:Notification) {
        inputSource.finish()
        if worker.isRunning { worker.terminate() }
    }
}
signal(SIGPIPE,SIG_IGN)
let app = NSApplication.shared
let koe = Koe()
app.delegate = koe
app.run()

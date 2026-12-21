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
    var startupTimedOut = false
    var receivedAudio: Bool {
        lock.lock()
        defer { lock.unlock() }
        return segments.receivedAudio
    }
    var hasSpeech: Bool {
        lock.lock()
        defer { lock.unlock() }
        return segments.hasSpeech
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

final class Koe: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let status = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
    let indicator = Indicator()
    let info = NSMenuItem()
    private var worker = Process()
    private var input = Pipe()
    private let recordItem = NSMenuItem()
    private let copyItem = NSMenuItem()
    private let restartItem = NSMenuItem()
    private var stopped = false

    func menuNeedsUpdate(_ menu: NSMenu) {
        let recording = capture != nil
        let keys = hotkey == nil ? "" : " ／ ⌃⌥V"
        recordItem.title = ready ? (recording ? "録音停止　⌃×1" : "録音開始　⌃×2") + keys
            : stopped ? "認識エンジン停止中" : recording ? "確定中…" : info.title
        info.isHidden = recordItem.title == info.title
        recordItem.isEnabled = ready && (recording || draft == nil)
        copyItem.title = draft == nil ? "直前の結果をコピー" : "下書きをコピー"
        copyItem.isEnabled = !(draft?.value ?? last).isEmpty
        restartItem.isHidden = !stopped
    }
    let controlShortcut = ControlShortcut()
    var hotkey: EventHotKeyRef?
    var capture: Capture?
    var preview: Timer?
    var insertion: Insertion?
    var draft: Draft?
    var inFlight: Segments.Kind?
    private var polish: Polish?
    private var rendered: (raw: String, shown: String)?
    private func beginPolish() {
        rendered = nil
        let queue = Polish()
        queue.hints = screenHints
        polish = queue
        queue.onChange = { [weak self, weak queue] in
            guard let self, let queue, self.polish === queue, self.ready,
                  self.capture != nil, !self.escaped, !self.flow.failed,
                  !self.flow.awaitingBoundary, self.draft == nil,
                  !self.flow.visible.isEmpty else { return }
            self.previewText(self.flow.visible)
        }
    }

    private func rawWritten(_ written: String) -> String {
        guard let rendered, rendered.shown == written else { return written }
        return rendered.raw
    }
    private let liveReturn = LiveReturn()
    private var finishingReturn = false

    private func listenForReturn(_ target: Insertion) {
        guard target.mode == .live else { return }
        liveReturn.canBegin = { [weak self, weak target] in
            guard let self, let target else { return false }
            // Leave the physical Return alone when the app already has all
            // confirmed text, or the user typed without dictating anything.
            let waiting = self.flow.hasPreview || self.inFlight == .commit ||
                self.capture?.hasSpeech == true || self.polish?.pending == true || target.updating
            return waiting && self.ready && self.capture != nil && self.insertion === target &&
                self.draft == nil && !self.escaped && !self.flow.awaitingBoundary &&
                !target.hasSelection && !target.stopped && self.lostAt == nil &&
                NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid
        }
        liveReturn.onReturn = { [weak self] id in
            guard let self, let capture = self.capture else { return }
            self.flow.submitTerminal(id)
            capture.boundary()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.liveReturn.token === id else { return }
                self.show("確定して送信中…", .recording)
                self.pump()
            }
        }
        liveReturn.onCancel = { [weak self, weak target] in
            guard let self else { return }
            target?.cancel()
            DispatchQueue.main.async { [weak self, weak target] in
                guard let self, let target, self.insertion === target else { return }
                self.endReturn(sent:false)
            }
        }
        if !liveReturn.listen(target.pid) { show("Enter待機なし・入力権限を確認してください", .error) }
    }

    private func sendAfterPolish(_ id: SubmissionToken, raw: String?, tail: String) {
        guard let raw, let target = insertion, ready, !escaped, !target.stopped else {
            endReturn(sent:false)
            return
        }
        finishingReturn = true
        let queue: Polish
        if let polish {
            queue = polish
            queue.append(tail)
        } else {
            queue = Polish()
            queue.hints = screenHints
            polish = queue
            queue.append(raw)
        }
        queue.finish(raw,timeout:4) { [weak self, weak target, weak queue] text in
            guard let self, let target, self.insertion === target,
                  self.liveReturn.token === id else { return }
            guard queue?.timedOut == false, self.ready, !self.escaped, !target.stopped,
                  target.updating || target.stillFocused else { self.endReturn(sent:false); return }
            self.last = text
            target.update(text,final:true) { [weak self, weak target] in
                guard let self, let target, self.insertion === target,
                      self.liveReturn.take(id) else { return }
                // Detach the process tap BEFORE posting Return. Invalidating
                // a tap while the event is in its queue can drop that event.
                self.liveReturn.stop()
                let sent = self.ready && !self.escaped && target.submitVerified(text)
                self.endReturn(sent:sent)
            }
        }
    }

    private func clearReturn() {
        liveReturn.stop()
        finishingReturn = false
    }

    private func endReturn(sent: Bool) {
        clearReturn()
        polish = nil
        rendered = nil
        insertion?.cancel()
        insertion = nil
        lostAt = nil
        indicator.hide()
        resumeAt = now + 0.30
        show(sent ? "送信しました・録音中" : "送信を中止しました", sent ? .recording : .error)
        pump()
    }

    private var flow = DictationFlow()
    private var watch: Timer?
    private var lostAt: TimeInterval?
    private var resumeAt: TimeInterval = 0
    private var escaped = false
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private func startWatching() {
        watch?.invalidate()
        let timer = Timer(timeInterval:0.10,repeats:true) { [weak self] _ in self?.checkDestination() }
        watch = timer
        RunLoop.main.add(timer,forMode:.common)
    }

    private func split(transfer: Bool) {
        guard let capture else { return }
        clearReturn()
        polish = nil
        if transfer { clearScreen() }
        flow.cut(written:rawWritten(insertion?.written ?? ""), uncertain:insertion?.unverified ?? false, transfer:transfer)
        rendered = nil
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
        // The process tap owns a deferred Return. A global monitor can observe
        // the same physical key before the audio boundary completes.
        if enter && liveReturn.pending { return }
        // Enter can arrive while the last correction is already being animated.
        guard capture != nil else {
            if !ready, let session = insertion {
                session.cancel()
                insertion = nil
                ready = worker.isRunning
                show("入力を中止しました")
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
        if liveReturn.pending {
            if let target = insertion, !target.updating && !target.stillFocused { endReturn(sent:false) }
            return
        }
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
        if !flow.awaitingBoundary && flow.visible.isEmpty && polish == nil { beginPolish() }
        lostAt = nil
        indicator.start(pid:target.pid) { [weak recording = capture] in recording?.meterLevel() ?? 0 }
        show("録音中・Control 1回で停止", .recording)
        listenForReturn(target)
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
    private var screenHints = [String]() {
        didSet { polish?.hints = screenHints }
    }
    private var scanID = UUID()
    private func clearScreen() {
        scanID = UUID()
        context = Data("[]".utf8)
        screenHints = []
    }
    var context = Data("[]".utf8)
    let scanner = DispatchQueue(label:"koe.context",qos:.userInitiated)
    let contextMenu = NSMenuItem(title:"画面の用語とアプリ名で補正（Haas・AFM）",action:#selector(toggleContext),keyEquivalent:"")
    @objc func toggleContext() {
        contextMenu.state = contextMenu.state == .on ? .off : .on
        UserDefaults.standard.set(contextMenu.state == .off,forKey:"disableContext")
        clearScreen()
    }
    func show(_ message:String, _ icon:MenuIcon = .idle) {
        if ready && capture == nil { indicator.hide() }
        info.title = message
        status.button?.image = icon.image
        status.button?.setAccessibilityLabel("Koe")
        status.button?.setAccessibilityValue(message)
        status.button?.toolTip = message
    }
    @objc private func prepareInputAccessibility(_ notification: Notification?) {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        Insertion.prepare(app)
    }
    func applicationDidFinishLaunching(_ note:Notification) {
        // A focused window alone does not imply that web inputs are exposed. Draft polling covers
        // recording immediately after activation and late permission grants.
        NSWorkspace.shared.notificationCenter.addObserver(self, selector:#selector(prepareInputAccessibility(_:)),
            name:NSWorkspace.didActivateApplicationNotification, object:nil)
        prepareInputAccessibility(nil)
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        info.isEnabled = false
        menu.addItem(info)
        for (item,name,action) in [(recordItem,"録音開始",#selector(toggle)),(copyItem,"直前の結果をコピー",#selector(copyLast)),(restartItem,"認識エンジンを再起動",#selector(startWorker))] {
            item.title = name
            item.target = self
            item.action = action
            menu.addItem(item)
        }
        contextMenu.target = self
        contextMenu.state = UserDefaults.standard.bool(forKey:"disableContext") ? .off : .on
        menu.addItem(contextMenu)
        menu.addItem(withTitle:"入力権限を確認",action:#selector(access),keyEquivalent:"").target = self
        menu.addItem(withTitle:"終了",action:#selector(quit),keyEquivalent:"").target = self
        status.menu = menu
        show("モデルを読み込み中")
        var spec = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _,_,_ in
            DispatchQueue.main.async { koe.toggle() }
            return noErr
        },1,&spec,nil,nil)
        _ = RegisterEventHotKey(UInt32(kVK_ANSI_V),UInt32(controlKey | optionKey),EventHotKeyID(signature:0x4b6f6521,id:1),GetApplicationEventTarget(),0,&hotkey)
        controlShortcut.install(for: self)
        startWorker()
    }

    @objc private func startWorker() {
        guard !worker.isRunning else { return }
        stopped = false
        ready = false
        show("認識エンジンを起動中…")
        let worker = Process(), output = Pipe()
        self.worker = worker
        input = Pipe()
        worker.executableURL = URL(fileURLWithPath:"/bin/bash")
        worker.arguments = [Bundle.main.path(forResource:"run",ofType:"sh")!]
        worker.standardInput = input
        worker.standardOutput = output
        worker.terminationHandler = { finished in DispatchQueue.main.async {
            guard self.worker === finished else { return }
            self.polish = nil
            self.clearReturn()
            self.stopped = true
            self.inFlight = nil
            self.indicator.hide()
            self.preview?.invalidate()
            self.watch?.invalidate()
            self.insertion?.cancel()
            self.insertion = nil
            self.draft?.recover(fallback: self.capture == nil ? "" : self.flow.recoveryPreview)
            self.inputSource.finish()
            self.capture?.engine.stop()
            self.clearScreen()
            self.capture = nil
            self.ready = false
            self.show("認識エンジン停止。メニューから再起動できます", .error)
        }}
        do { try worker.run() } catch { stopped = true; show("起動できません", .error); return }
        DispatchQueue.global().async {
            var pending = Data()
            while true {
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                pending.append(chunk)
                while let end = pending.firstIndex(of:10) {
                    let line = pending.prefix(upTo:end)
                    if let obj = try? JSONSerialization.jsonObject(with:line) as? [String:Any] {
                        DispatchQueue.main.async { if self.worker === worker && !self.stopped { self.receive(obj) } }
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
            if liveReturn.pending {
                insertion?.cancel()
                insertion = nil
                polish = nil
            }
            clearReturn()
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
            show("下書きを確認してください")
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self, weak recording] in
            guard let self, let recording, self.capture === recording, self.ready,
                  !recording.receivedAudio else { return }
            // Drain normally so a late first buffer is never discarded.
            recording.startupTimedOut = true
            self.toggle()
        }
        inputSource.begin()
        clearScreen()
        let requestID = scanID
        if contextMenu.state == .on, let pid, let insertion {
            let terminal = insertion.mode == .terminal
            let pane = terminal ? focused(pid) : nil
            scanner.async { [weak recording] in
                let vocabulary = terminal ? ScreenVocabulary() : Context.scan(pid)
                let terms = terminal ? Context.terminal(pid,pane:pane) : vocabulary.english
                DispatchQueue.main.async {
                    guard let recording, self.capture === recording, self.scanID == requestID,
                          NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, self.contextMenu.state == .on,
                          let data = try? JSONEncoder().encode(terms) else {return}
                    self.context = data
                    self.screenHints = vocabulary.hints
                }
            }
        }
        if insertion?.hasDestination == true && insertion?.mode == .live {
            indicator.start(pid:insertion?.pid) { [weak recording] in recording?.meterLevel() ?? 0 }
        } else {
            insertion = nil
            openDraft()
        }
        if draft == nil { beginPolish() }
        flow.restart()
        last = ""
        escaped = false
        lostAt = nil
        resumeAt = 0
        startWatching()
        show(draft != nil ? "下書きに録音中" : "録音中・Control 1回で停止", .recording)
        if let insertion { listenForReturn(insertion) }
        let tick = Timer(timeInterval:0.16,repeats:true) { [weak self] _ in self?.pump() }
        preview = tick
        RunLoop.main.add(tick,forMode:.common)
    }

    // One response at a time. On stop drain all completed segments before the tail.
    func pump() {
        guard !finishingReturn, inFlight == nil, let request = capture?.next(stopping:!ready,preview:true) else { return }
        inFlight = request.kind
        var packet = Data(request.packet.prefix(8))
        let context = contextMenu.state == .on ? self.context : Data("null".utf8)
        var count = UInt32(context.count) | (request.kind == .preview ? 0x80000000 : 0)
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
        writer.async { [input] in
            do { try input.fileHandleForWriting.write(contentsOf:packet) }
            catch { DispatchQueue.main.async {
                guard self.input === input, !self.stopped else { return }
                self.indicator.hide()
                self.show("認識エンジンとの通信失敗", .error)
            } }
        }
    }
    func receive(_ obj:[String:Any]) {
        if let message = obj["setup"] as? String {show(message);return}
        if obj["ready"] != nil {
            ready = true
            Polish.warm()
            NSLog("Koe ready · shortcut %@ · %@", hotkey == nil ? "unavailable" : "⌃⌥V",permissions)
            show((hotkey == nil ? "メニューから録音・" : "Control 2回で録音・") + permissions,AXIsProcessTrusted() && AVCaptureDevice.authorizationStatus(for:.audio) != .denied ? .idle : .error)
            return
        }
        guard let kind = inFlight else {return}
        inFlight = nil
        let fragment = obj["text"] as? String
        let preview = flow.recoveryPreview
        let result = flow.accept(kind,fragment)
        if let result = flow.terminalResult {
            if liveReturn.token === result.id {
                sendAfterPolish(result.id,raw:result.text,tail:fragment ?? "")
                return
            }
            if draft == nil {
                if ready && !flow.awaitingBoundary && insertion != nil { beginPolish() }
                pump()
                return
            }
            let text = ready && !escaped ? result.text : nil
            let finished: (Bool) -> Void = { [weak self] sent in
                guard let self else { return }
                if !sent {
                    self.show("送信を中止しました", .error)
                } else {
                    self.show("送信しました・録音中", .recording)
                }
            }
            if let draft { draft.submitFinal(result.id, text:text, completion:finished) }
            else { finished(false) }
        }
        if kind == .boundary, ready, !escaped, !flow.failed, !flow.awaitingBoundary,
           draft == nil, insertion?.mode == .live, result == "" { beginPolish() }
        if !escaped, !flow.failed, kind == .commit || kind == .final {
            polish?.append(fragment ?? "")
        }
        if kind != .final {
            if ready, !flow.failed, let result, !result.isEmpty { previewText(result) }
            if !ready || kind != .preview || flow.awaitingBoundary { pump() }
            return
        }
        let raw = result ?? ""
        if let polish, !escaped, !flow.failed, insertion != nil, draft == nil {
            inFlight = .final
            show("文章を整えています…")
            polish.finish(raw) { [weak self, weak polish] formatted in
                guard let self, let polish, self.polish === polish else { return }
                self.inFlight = nil
                let use = !self.escaped && self.insertion?.stillFocused == true
                self.complete(use ? formatted : raw, preview:preview)
            }
            return
        }
        complete(raw, preview:preview)
    }

    private func complete(_ text: String, preview: String) {
        polish = nil
        defer { rendered = nil }
        let noAudio = capture?.startupTimedOut == true && capture?.receivedAudio == false
        capture = nil
        clearScreen()
        if noAudio && !escaped {
            insertion?.cancel()
            insertion = nil
            draft?.dismiss()
            draft = nil
            ready = worker.isRunning
            show("マイクから音声データが届きません。入力機器を確認してください", .error)
            return
        }
        if !text.isEmpty { last = text }
        if escaped || flow.failed {
            insertion?.cancel()
            insertion = nil
            ready = worker.isRunning
            if escaped {
                draft?.dismiss()
                draft = nil
                show("録音を終了しました")
            } else {
                // The last displayed words may be newer than the committed prefix.
                let fallback = preview.isEmpty ? text : preview
                draft?.recover(fallback: fallback)
                last = draft?.value ?? fallback
                show("一部の認識に失敗しました", .error)
            }
            return
        }
        if draft == nil && insertion == nil && !text.isEmpty { openDraft(continuing:true) }
        if let draft {
            ready = true
            if text.isEmpty {
                draft.dismiss()
                self.draft = nil
                show("録音を終了しました")
            } else {
                draft.finish(text)
                show("下書き・入力欄を選ぶと転記します")
            }
            return
        }
        guard let session = insertion else { ready = worker.isRunning; show("録音を終了しました"); return }
        if !session.updating, !session.stillFocused, !session.unverified, text.hasPrefix(rawWritten(session.written)) {
            let tail = String(text.dropFirst(rawWritten(session.written).count))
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
        guard !liveReturn.pending else { return }
        if let draft { draft.update(text) }
        else if let session = insertion, lostAt == nil {
            if session.updating || session.stillFocused {
                let shown = polish?.preview(text) ?? text
                session.update(shown,final:false) { [weak self, weak session] in
                    guard let self, let session, self.insertion === session, session.written == shown else { return }
                    self.rendered = (text, shown)
                }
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
                self.show("入力を中止しました", .error)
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
        clearReturn()
        if worker.isRunning { worker.terminate() }
    }
}
signal(SIGPIPE,SIG_IGN)
let app = NSApplication.shared
let koe = Koe()
app.delegate = koe
app.run()

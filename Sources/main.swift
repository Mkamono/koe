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
    var committed = ""
    var segmentFailed = false
    let writer = DispatchQueue(label:"koe.audio")
    var permissions:String {
        let ax = AXIsProcessTrusted() ? "入力可" : "入力権限なし"
        let mic = AVCaptureDevice.authorizationStatus(for:.audio) == .authorized ? "マイク可" : "マイク未許可"
        return ax + "・" + mic
    }
    var ready = false
    var last = ""
    var context = Data("[]".utf8)
    let scanner = DispatchQueue(label:"koe.context",qos:.userInitiated)
    let contextMenu = NSMenuItem(title:"画面の英単語で補正",action:#selector(toggleContext),keyEquivalent:"")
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
    func applicationDidFinishLaunching(_ note:Notification) {
        let menu = NSMenu()
        menu.addItem(info)
        for (name,action) in [("録音開始・停止    ⌃×2 ／ ⌃⌥V",#selector(toggle)),("直前の結果をコピー",#selector(copyLast)),("入力権限を確認",#selector(access)),("終了",#selector(quit))] {
            menu.addItem(withTitle:name, action:action, keyEquivalent:"").target = self
        }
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
        if result != noErr { menu.item(at:1)?.title = "録音開始・停止    ⌃×2" }
        controlShortcut.install(for: self)
        worker.executableURL = URL(fileURLWithPath:"/bin/bash")
        worker.arguments = [Bundle.main.path(forResource:"run",ofType:"sh")!]
        worker.standardInput = input
        worker.standardOutput = output
        worker.terminationHandler = { _ in DispatchQueue.main.async {
            self.indicator.hide()
            self.preview?.invalidate()
            self.draft?.dismiss()
            self.draft = nil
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
        if IsSecureEventInputEnabled() || insertion?.stopped == true { show("保護された入力欄です", .error); return }
        let recording = Capture()
        do { try recording.start() } catch { show("マイクを開始できません", .error); return }
        capture = recording
        context = Data("[]".utf8)
        if contextMenu.state == .on, let pid, insertion != nil {
            scanner.async { [weak recording] in
                let terms = Context.scan(pid)
                DispatchQueue.main.async {
                    guard let recording, self.capture === recording, self.contextMenu.state == .on,
                          let data = try? JSONEncoder().encode(terms) else {return}
                    self.context = data
                }
            }
        }
        if insertion?.hasDestination == true {
            indicator.start(pid:insertion?.pid) { [weak recording] in recording?.meterLevel() ?? 0 }
        } else {
            insertion = nil
            openDraft()
        }
        committed = ""
        segmentFailed = false
        show(draft != nil ? "下書きに録音中" : "録音中・Control 2回で停止", .recording)
        let tick = Timer(timeInterval:0.45,repeats:true) { [weak self] _ in self?.pump() }
        preview = tick
        RunLoop.main.add(tick,forMode:.common)
    }

    // One response at a time. On stop drain all completed segments before the tail.
    func pump() {
        guard inFlight == nil, let request = capture?.next(stopping:!ready,preview:draft != nil || insertion?.stopped == false) else { return }
        inFlight = request.kind
        var packet = Data(request.packet.prefix(8))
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
        if kind == .preview {
            if ready, let fragment, !fragment.isEmpty {
                previewText(committed + fragment)
            }
            if !ready { pump() }
            return
        }
        if let fragment { committed += fragment }
        else { segmentFailed = true }
        if kind == .commit {
            if ready && !segmentFailed && !committed.isEmpty {
                previewText(committed)
            }
            pump()
            return
        }
        capture = nil
        context = Data("[]".utf8)
        let text = committed
        committed = ""
        if segmentFailed {
            draft?.dismiss()
            draft = nil
            last = text
            ready = true
            show("一部の認識に失敗・辞書を確認", .error)
            return
        }
        last = text
        if let draft {
            ready = true
            if text.isEmpty {
                draft.dismiss()
                self.draft = nil
                show("発話なし・入力しませんでした")
            } else {
                draft.finish(text)
                show("下書き・入力欄を選ぶと転記します")
            }
            return
        }
        finishInsertion(text)
    }

    private func previewText(_ text:String) {
        if let draft { draft.update(text) }
        else { insertion?.update(text,final:false) {} }
    }

    private func openDraft() {
        let panel = Draft()
        draft = panel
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
                self.ready = false
                self.last = text
                self.finishInsertion(text)
            } else if let recording = self.capture {
                self.indicator.start(pid:target.pid) { [weak recording] in recording?.meterLevel() ?? 0 }
                self.show("録音中・Control 2回で停止", .recording)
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
        session.update(text,final:true) {
            self.insertion = nil
            self.ready = self.worker.isRunning
            if session.stopped || session.written != text {
                self.show("入力未完了・全文をコピーできます", .error)
            } else if text.isEmpty {
                self.show("発話なし・入力しませんでした")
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
        if worker.isRunning { worker.terminate() }
    }
}
signal(SIGPIPE,SIG_IGN)
let app = NSApplication.shared
let koe = Koe()
app.delegate = koe
app.run()

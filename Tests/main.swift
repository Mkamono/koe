import Foundation

precondition(TerminalReturn.matches(36,flags:[]))
precondition(TerminalReturn.matches(76,flags:.maskNumericPad))
precondition(!TerminalReturn.matches(36,flags:.maskShift))
precondition(!TerminalReturn.matches(36,flags:.maskCommand))
precondition(!TerminalReturn.matches(48,flags:[]))
var submission = TerminalReturn()
precondition(!submission.begin("  \n", repeating:false))
precondition(!submission.begin("長押し", repeating:true))
precondition(submission.begin("下書き", repeating:false))
precondition(!submission.begin("二重送信", repeating:false))
precondition(submission.take())
precondition(!submission.take())
precondition(submission.begin("次の文", repeating:false))
_ = submission.take() // Interrupted by a manual edit.
precondition(!submission.take())
precondition(Context.terminalRange(CFRange(location:0,length:0)) == nil)
precondition(Context.terminalRange(CFRange(location:-1,length:20)) == nil)
precondition(Context.terminalRange(CFRange(location:Int.max,length:2)) == nil)
let shortRange = Context.terminalRange(CFRange(location:120,length:30))!
precondition(shortRange.location == 120 && shortRange.length == 30)
let largeRange = Context.terminalRange(CFRange(location:2000,length:6000))!
precondition(largeRange.location == 3904 && largeRange.length == 4096)
precondition(Context.terminalWords("terraform GitHub terraform123 Terraform") == ["Terraform","GitHub"])
let lines = (0..<90).map { "Word" + String(repeating:"a",count:$0 / 10) + String(repeating:"b",count:$0 % 10) }
let recent = Context.terminalWords(lines.joined(separator:"\n"))
precondition(recent.count == 80 && recent.first == lines.last && !recent.contains(lines[0]))
print("Terminal visible range and recent words OK")
let terminal = InputMode(bundleID:"com.apple.Terminal")
precondition(terminal == .terminal)
precondition(!terminal.accepts(final:false,selected:false))
precondition(terminal.accepts(final:true,selected:false))
precondition(!terminal.accepts(final:true,selected:true))
precondition(terminal.payload("あいえ\n日本語\t\u{1b}") == "あいえ 日本語  ")
for id in ["com.googlecode.iterm2","com.apple.TextEdit",nil] {
    let mode = InputMode(bundleID:id)
    precondition(mode == .live && mode.accepts(final:false,selected:false))
    precondition(mode.accepts(final:true,selected:true))
    precondition(mode.payload("a\nb") == "a\nb")
}

precondition(Context.words("画面でRayvy、Terraform GitHubを使う。") == ["Rayvy","Terraform","GitHub"])
precondition(Context.words("ID abcd12345 aaa_bbbb 123456") == [])
for rate in [16000,48000,384000] {
    var stream = Segments()
    var sent = 0, received = 0
    var committed = 0
    let samples = [Float](repeating:0.1,count:1024)
    for i in 0..<(rate*32/1024) {
        samples.withUnsafeBufferPointer {
            stream.append($0,rms:0.1,rate:rate)
        }
        sent += 4096
        if i % 25 == 0, let req = stream.next(rate:UInt32(rate),stopping:false,preview:true) {
            precondition(req.packet.count <= 32_000_000)
            if req.kind == .commit {received += req.packet.count-8; committed += 1}
        }
    }
    while let req = stream.next(rate:UInt32(rate),stopping:true,preview:false) {
        received += req.packet.count-8
        if req.kind == .final {break}
    }
    precondition(committed >= 2 && received == sent)
}
print("Context and segmentation OK")

for state in MenuIcon.allCases {
    let icon = state.image
    precondition(icon.size.width == 18 && icon.size.height == 18)
    precondition(icon.isTemplate == (state == .idle))
    precondition(icon.accessibilityDescription == "Koe")
}
print("Menu icon states OK")

func checkGesture(_ events: [(ControlGesture.Input, Double)], active: Bool = false,
                  expected: [ControlGesture.Action]) {
    var gesture = ControlGesture()
    var recording = active
    var actions = [ControlGesture.Action]()
    for (event, time) in events {
        let action = gesture.handle(event, at: time, recording: recording)
        if action == .start || action == .stop {
            actions.append(action)
            recording = action == .start
        }
    }
    precondition(actions == expected, "Unexpected gesture actions: \(actions)")
}
let tap: [(ControlGesture.Input, Double)] = [(.down,0),(.up,0.07)]
let twice = tap + [(.down,0.16)]
checkGesture(tap, active:true, expected:[.stop])
checkGesture([(.down,0)], active:true, expected:[])
checkGesture([(.down,0),(.other,0.03),(.up,0.12)], active:true, expected:[])
checkGesture([(.down,0),(.other,0.1),(.up,0.15),(.down,0.2),(.up,0.3)], active:true, expected:[.stop])
checkGesture(twice + [(.up,0.22),(.down,0.7),(.up,0.8)], expected:[.start,.stop])
checkGesture(twice + [(.arm,0.24),(.up,0.27),(.down,0.7),(.up,0.8)], expected:[.start,.stop])
checkGesture(tap, expected: [])
checkGesture(twice + [(.up,0.22)], expected: [.start])
checkGesture(twice + [(.arm,0.235),(.up,0.29)], expected: [.start])
checkGesture(twice + [(.arm,0.235),(.up,1.1)], expected: [.start,.stop])
checkGesture(twice + [(.arm,0.235),(.other,0.6),(.up,1.1)], expected: [.start,.stop])
checkGesture(twice + [(.up,0.22)], active:true, expected: [.stop])
checkGesture(twice + [(.up,1.1)], active:true, expected: [.stop])
checkGesture(tap + [(.down,0.6),(.up,0.7)], expected: [])
checkGesture([(.down,0),(.up,0.5),(.down,0.6),(.up,0.7)], expected: [])
checkGesture(twice + [(.other,0.19),(.up,0.21)], expected: [])
checkGesture(tap + [(.other,0.1),(.down,0.14),(.up,0.18)], expected: [])
print("Control gestures OK")

precondition(DictationKey(36, modifiers:[]) == .enter)
precondition(DictationKey(36, modifiers:.shift) == .enter)
precondition(DictationKey(76, modifiers:.numericPad) == .enter)
precondition(DictationKey(53, modifiers:[]) == .escape)
precondition(DictationKey(48, modifiers:[]) == .ignore)
precondition(DictationKey(9, modifiers:.command) == .edit)
precondition(DictationKey(9, modifiers:[.control,.option]) == .ignore)
precondition(DictationKey(51, modifiers:[]) == .edit)

var flow = DictationFlow()
precondition(flow.accept(.preview,"送信") == "送信")
flow.cut(written:"送信",uncertain:false,transfer:false)
precondition(flow.accept(.preview,"送信前") == nil)
precondition(flow.accept(.commit,"送信") == nil)
precondition(flow.accept(.boundary,"前") == "")
precondition(flow.recovery == "前")
precondition(flow.accept(.preview,"次") == "次")
flow.cut(written:"次",uncertain:false,transfer:true)
precondition(flow.accept(.boundary,"次の文") == "の文")
precondition(flow.accept(.preview,"です") == "の文です")
flow.cut(written:"の文",uncertain:false,transfer:false)
flow.cut(written:"",uncertain:false,transfer:false)
precondition(flow.accept(.boundary,"です") == nil)
precondition(flow.accept(.boundary,"") == "")
precondition(flow.recovery == "前\nです")
flow.clearRecovery()
flow.cut(written:"元の文章",uncertain:false,transfer:true)
precondition(flow.accept(.boundary,"修正した文章") == "")
precondition(flow.recovery == "修正した文章")
flow.cut(written:"",uncertain:true,transfer:true)
precondition(flow.accept(.boundary,"確認待ち") == "")
precondition(flow.accept(.final,"新規") == "新規")
flow.restart()
precondition(flow.visible.isEmpty && flow.recovery == "修正した文章\n確認待ち")
var divided = Segments()
let first = [Float](repeating:0.25,count:4800)
first.withUnsafeBufferPointer { divided.append($0,rms:0.25,rate:16000) }
precondition(divided.next(rate:16000,stopping:false,preview:true)?.kind == .preview)
divided.boundary()
divided.boundary()
first.withUnsafeBufferPointer { divided.append($0,rms:0.25,rate:16000) }
let before = divided.next(rate:16000,stopping:true,preview:false)!
precondition(before.kind == .boundary && before.packet.count == 19208)
let empty = divided.next(rate:16000,stopping:true,preview:false)!
precondition(empty.kind == .boundary && empty.packet.count == 8)
let after = divided.next(rate:16000,stopping:true,preview:false)!
precondition(after.kind == .final && after.packet.count == 19208)
print("Dictation boundaries, delayed results, focus transfer and recovery OK")

var terminalFlow = DictationFlow()
let firstID = UUID(), secondID = UUID()
terminalFlow.accept(.preview, "ビバルディ")
terminalFlow.submitTerminal(firstID)
precondition(terminalFlow.awaitingBoundary && terminalFlow.terminalResult == nil)
terminalFlow.accept(.preview, "遅れて届いた途中結果")
precondition(terminalFlow.visible.isEmpty && terminalFlow.terminalResult == nil)
terminalFlow.accept(.boundary, "Vivaldiを開いて")
precondition(terminalFlow.terminalResult?.id == firstID)
precondition(terminalFlow.terminalResult?.text == "Vivaldiを開いて")
precondition(terminalFlow.accept(.preview, "次の発話") == "次の発話")
precondition(terminalFlow.terminalResult == nil && terminalFlow.recovery.isEmpty)
terminalFlow.accept(.commit, "前半")
terminalFlow.accept(.preview, "コーデックス")
terminalFlow.submitTerminal(secondID)
terminalFlow.accept(.boundary, "Codexです")
precondition(terminalFlow.terminalResult?.text == "前半Codexです")
precondition(terminalFlow.terminalResult?.id == secondID)
terminalFlow.accept(.commit, "未完の")
terminalFlow.accept(.preview, "コマンド")
terminalFlow.submitTerminal(firstID)
terminalFlow.accept(.boundary, "")
precondition(terminalFlow.terminalResult?.text == nil && terminalFlow.recovery == "未完のコマンド")
terminalFlow.clearRecovery()
terminalFlow.accept(.preview, "送信しない")
terminalFlow.submitTerminal(firstID)
terminalFlow.accept(.boundary, nil)
precondition(terminalFlow.failed && terminalFlow.terminalResult?.text == nil && terminalFlow.recovery == "送信しない")
terminalFlow.restart()
terminalFlow.accept(.commit, "確定済み")
terminalFlow.submitTerminal(secondID)
terminalFlow.accept(.boundary, "")
precondition(terminalFlow.terminalResult?.text == "確定済み")
precondition(terminalFlow.accept(.final, "次の文") == "次の文")
print("Terminal waits for corrected boundaries, isolates later speech and rejects failed or incomplete results")

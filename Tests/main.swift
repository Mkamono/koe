import AppKit
import Foundation

// Optimized Swift preconditions trap without a source location on hosted runners.
func check(_ passed: Bool, _ reason: @autoclosure () -> String = "check failed", line: Int = #line) {
    guard passed else {
        FileHandle.standardError.write(Data("Tests/main.swift:\(line): \(reason())\n".utf8))
        exit(1)
    }
}

let area = CGRect(x:-1600,y:40,width:1600,height:1000)
let draftFrame = CGRect(x:-1005,y:466,width:410,height:148)
let position = DraftPosition(display:"external",frame:draftFrame,visible:area)
let decoded = try! JSONDecoder().decode(DraftPosition.self, from:JSONEncoder().encode(position))
check(decoded.display == "external" && decoded.origin(size:draftFrame.size,visible:area) == draftFrame.origin)
let smaller = CGRect(x:0,y:20,width:1010,height:648)
check(decoded.origin(size:draftFrame.size,visible:smaller) == CGPoint(x:300,y:270))
let outside = DraftPosition(display:"",frame:draftFrame.offsetBy(dx:-900,dy:1000),visible:area)
check(outside.origin(size:draftFrame.size,visible:smaller) == CGPoint(x:0,y:520))
print("Draft position persistence and visible bounds OK")

check(TerminalReturn.matches(36,flags:[]))
check(TerminalReturn.matches(76,flags:.maskNumericPad))
check(!TerminalReturn.matches(36,flags:.maskShift))
check(!TerminalReturn.matches(36,flags:.maskCommand))
check(!TerminalReturn.matches(48,flags:[]))
var submission = TerminalReturn()
check(!submission.begin("  \n", repeating:false))
check(!submission.begin("長押し", repeating:true))
check(submission.begin("下書き", repeating:false))
check(!submission.begin("二重送信", repeating:false))
check(submission.take())
check(!submission.take())
check(submission.begin("次の文", repeating:false))
_ = submission.take() // Interrupted by a manual edit.
check(!submission.take())
check(Context.terminalRange(CFRange(location:0,length:0)) == nil)
check(Context.terminalRange(CFRange(location:-1,length:20)) == nil)
check(Context.terminalRange(CFRange(location:Int.max,length:2)) == nil)
let shortRange = Context.terminalRange(CFRange(location:120,length:30))!
check(shortRange.location == 120 && shortRange.length == 30)
let largeRange = Context.terminalRange(CFRange(location:2000,length:6000))!
check(largeRange.location == 3904 && largeRange.length == 4096)
check(Context.words("dot Git Hub ID ab dot_abc dot123 @dot") == ["dot","Git","Hub"])
check(Context.terminalWords("Dot Git Hub dot") == ["dot","Hub","Git"])
check(Context.terminalWords("terraform GitHub terraform123 Terraform") == ["Terraform","GitHub"])
let lines = (0..<90).map { "Word" + String(repeating:"a",count:$0 / 10) + String(repeating:"b",count:$0 % 10) }
let recent = Context.terminalWords(lines.joined(separator:"\n"))
check(recent.count == 80 && recent.first == lines.last && !recent.contains(lines[0]))
print("Terminal visible range and recent words OK")
let terminal = InputMode(bundleID:"com.apple.Terminal")
check(terminal == .terminal)
check(!terminal.accepts(final:false,selected:false))
check(terminal.accepts(final:true,selected:false))
check(!terminal.accepts(final:true,selected:true))
check(terminal.payload("あいえ\n日本語\t\u{1b}") == "あいえ 日本語  ")
for id in ["com.googlecode.iterm2","com.apple.TextEdit",nil] {
    let mode = InputMode(bundleID:id)
    check(mode == .live && mode.accepts(final:false,selected:false))
    check(mode.accepts(final:true,selected:true))
    check(mode.payload("a\nb") == "a\nb")
}

check(Context.words("画面でRayvy、Terraform GitHubを使う。") == ["Rayvy","Terraform","GitHub"])
check(Context.words("ID abcd12345 aaa_bbbb 123456") == [])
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
            check(req.packet.count <= 32_000_000)
            if req.kind == .commit {received += req.packet.count-8; committed += 1}
        }
    }
    while let req = stream.next(rate:UInt32(rate),stopping:true,preview:false) {
        received += req.packet.count-8
        if req.kind == .final {break}
    }
    check(committed >= 2 && received == sent)
}
print("Context and segmentation OK")

var silent = Segments()
check(!silent.receivedAudio)
silent.boundary()
check(!silent.receivedAudio)
_ = silent.next(rate:16000, stopping:false, preview:false)
[Float](repeating:0,count:1024).withUnsafeBufferPointer {
    silent.append($0, rms:0, rate:16000)
}
check(silent.receivedAudio && !silent.hasSpeech)
_ = silent.next(rate:16000, stopping:true, preview:false)
check(silent.receivedAudio && !Segments().receivedAudio)

for state in MenuIcon.allCases {
    let icon = state.image
    check(icon.size.width == 18 && icon.size.height == 18)
    check(icon.isTemplate == (state == .idle))
    check(icon.accessibilityDescription == "Koe")
}
print("Menu icon states OK")

func checkGesture(_ events: [(ControlGesture.Input, Double)], active: Bool = false,
                  consumedKeyAt: Double? = nil, expected: [ControlGesture.Action]) {
    var gesture = ControlGesture()
    var recording = active
    var actions = [ControlGesture.Action]()
    for (event, time) in events {
        let count: UInt32 = time >= (consumedKeyAt ?? .infinity) ? 1 : 0
        let action = gesture.handle(event, at: time, recording: recording, keyCount: count)
        if action == .start || action == .stop {
            actions.append(action)
            recording = action == .start
        }
    }
    check(actions == expected, "Unexpected gesture actions: \(actions)")
}
let tap: [(ControlGesture.Input, Double)] = [(.down,0),(.up,0.07)]
let twice = tap + [(.down,0.16)]
checkGesture(tap, active:true, expected:[.stop])
checkGesture([(.down,0)], active:true, expected:[])
checkGesture([(.down,0),(.other,0.03),(.up,0.12)], active:true, expected:[])
checkGesture([(.down,0),(.other,0.1),(.up,0.15),(.down,0.2),(.up,0.3)], active:true, expected:[.stop])
checkGesture(twice + [(.up,0.22),(.down,0.7),(.up,0.8)], expected:[.start,.stop])
checkGesture(twice + [(.up,0.27),(.down,0.7),(.up,0.8)], expected:[.start,.stop])
checkGesture(tap, expected: [])
checkGesture(twice + [(.up,0.22)], expected: [.start])
let chords: [(ControlGesture.Input, Double)] = [(.down,0),(.other,0.04),(.up,0.07),
                                              (.down,0.16),(.other,0.28),(.up,0.32)]
checkGesture(chords, expected: [])
checkGesture(chords, active:true, expected: [])
checkGesture(twice + [(.other,0.30),(.up,0.33)], expected: [])
for consumed in [0.04, 0.12, 0.28] {
    checkGesture(twice + [(.up,0.33)], consumedKeyAt:consumed, expected: [])
    checkGesture(twice + [(.arm,0.47),(.up,1.1)], consumedKeyAt:consumed, expected: [])
}
checkGesture(twice + [(.arm,0.47),(.up,1.1)], expected: [.start,.stop])
checkGesture(twice + [(.arm,0.47),(.other,0.6),(.up,1.1)], expected: [.start,.stop])
checkGesture(twice + [(.up,0.22)], active:true, expected: [.stop])
checkGesture(twice + [(.up,1.1)], active:true, expected: [.stop])
checkGesture(tap + [(.down,0.6),(.up,0.7)], expected: [])
checkGesture([(.down,0),(.up,0.5),(.down,0.6),(.up,0.7)], expected: [])
checkGesture(twice + [(.other,0.19),(.up,0.21)], expected: [])
checkGesture(tap + [(.other,0.1),(.down,0.14),(.up,0.18)], expected: [])
print("Control gestures OK")

check(DictationKey(36, modifiers:[]) == .enter)
check(DictationKey(36, modifiers:.shift) == .enter)
check(DictationKey(76, modifiers:.numericPad) == .enter)
check(DictationKey(53, modifiers:[]) == .escape)
check(DictationKey(48, modifiers:[]) == .ignore)
check(DictationKey(9, modifiers:.command) == .edit)
check(DictationKey(9, modifiers:[.control,.option]) == .ignore)
check(DictationKey(51, modifiers:[]) == .edit)

print("Dictation key handling OK")
var flow = DictationFlow()
check(flow.accept(.preview,"送信") == "送信")
flow.cut(written:"送信",uncertain:false,transfer:false)
check(flow.accept(.preview,"送信前") == nil)
check(flow.accept(.commit,"送信") == nil)
check(flow.accept(.boundary,"前") == "")
check(flow.accept(.preview,"次") == "次")
flow.cut(written:"次",uncertain:false,transfer:true)
check(flow.accept(.boundary,"次の文") == "の文")
check(flow.accept(.preview,"です") == "の文です")
flow.cut(written:"の文",uncertain:false,transfer:false)
flow.cut(written:"",uncertain:false,transfer:false)
check(flow.accept(.boundary,"です") == nil)
check(flow.accept(.boundary,"") == "")
flow.cut(written:"元の文章",uncertain:false,transfer:true)
check(flow.accept(.boundary,"修正した文章") == "")
flow.cut(written:"",uncertain:true,transfer:true)
check(flow.accept(.boundary,"確認待ち") == "")
check(flow.accept(.final,"新規") == "新規")
flow.restart()
check(flow.visible.isEmpty)
print("Dictation cuts OK")
var divided = Segments()
let first = [Float](repeating:0.25,count:4800)
first.withUnsafeBufferPointer { divided.append($0,rms:0.25,rate:16000) }
check(divided.next(rate:16000,stopping:false,preview:true)?.kind == .preview)
divided.boundary()
divided.boundary()
first.withUnsafeBufferPointer { divided.append($0,rms:0.25,rate:16000) }
let before = divided.next(rate:16000,stopping:true,preview:false)!
check(before.kind == .boundary && before.packet.count == 19208)
let empty = divided.next(rate:16000,stopping:true,preview:false)!
check(empty.kind == .boundary && empty.packet.count == 8)
let after = divided.next(rate:16000,stopping:true,preview:false)!
check(after.kind == .final && after.packet.count == 19208)
print("Dictation boundaries, delayed results, focus transfer OK")

var terminalFlow = DictationFlow()
let firstID = SubmissionToken(), secondID = SubmissionToken()
terminalFlow.accept(.preview, "ビバルディ")
terminalFlow.submitTerminal(firstID)
check(terminalFlow.awaitingBoundary && terminalFlow.terminalResult == nil)
terminalFlow.accept(.preview, "遅れて届いた途中結果")
check(terminalFlow.visible.isEmpty && terminalFlow.terminalResult == nil)
terminalFlow.accept(.boundary, "Vivaldiを開いて")
check(terminalFlow.terminalResult?.id === firstID)
check(terminalFlow.terminalResult?.text == "Vivaldiを開いて")
check(terminalFlow.accept(.preview, "次の発話") == "次の発話")
check(terminalFlow.terminalResult == nil)
terminalFlow.accept(.commit, "前半")
terminalFlow.accept(.preview, "コーデックス")
terminalFlow.submitTerminal(secondID)
terminalFlow.accept(.boundary, "Codexです")
check(terminalFlow.terminalResult?.text == "前半Codexです")
check(terminalFlow.terminalResult?.id === secondID)
terminalFlow.accept(.commit, "未完の")
terminalFlow.accept(.preview, "コマンド")
terminalFlow.submitTerminal(firstID)
terminalFlow.accept(.boundary, "")
check(terminalFlow.terminalResult?.text == nil)
terminalFlow.accept(.preview, "送信しない")
terminalFlow.submitTerminal(firstID)
terminalFlow.accept(.boundary, nil)
check(terminalFlow.failed && terminalFlow.terminalResult?.text == nil)
check(terminalFlow.recoveryPreview == "送信しない")
terminalFlow.restart()
terminalFlow.accept(.commit, "確定済み")
terminalFlow.submitTerminal(secondID)
terminalFlow.accept(.boundary, "")
check(terminalFlow.terminalResult?.text == "確定済み")
check(terminalFlow.accept(.final, "次の文") == "次の文")
print("Terminal waits for corrected boundaries, isolates later speech and rejects failed or incomplete results")

var requests = AccessibilityRequests()
let browser = "com.vivaldi.Vivaldi"
check(requests.request(bundle:nil,pid:1,now:0) == nil)
check(requests.request(bundle:"com.apple.Terminal",pid:1,now:0) == nil)
check(requests.request(bundle:browser,pid:2,now:0) == "AXEnhancedUserInterface")
check(requests.request(bundle:"com.tinyspeck.slackmacgap",pid:3,now:1) == "AXManualAccessibility")
check(requests.request(bundle:"com.anthropic.claudefordesktop",pid:5,now:1) == "AXManualAccessibility")
check(requests.request(bundle:"com.google.Chrome",pid:6,now:1) == "AXEnhancedUserInterface")
check(requests.request(bundle:"com.tinyspeck.slackmacgap",pid:3,now:2) == nil)
do {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let app = root.appendingPathComponent("Another.app")
    try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Frameworks/Electron Framework.framework"),
                                            withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at:root) }
    check(requests.request(bundle:"example.native",url:root,pid:7,now:2) == nil)
    check(requests.request(bundle:"example.desktop",url:app,pid:8,now:2) == "AXManualAccessibility")
    check(requests.request(bundle:"example.desktop",url:app,pid:8,now:3) == nil)
    check(requests.request(bundle:"example.desktop",url:app,pid:9,now:3) == "AXManualAccessibility")
}
for tick in 1...65 {
    check(requests.request(bundle:browser,pid:2,now:Double(tick)*0.15) == nil)
}
check(requests.request(bundle:browser,pid:2,now:10) != nil)
check(requests.request(bundle:browser,pid:4,now:11) != nil)

check(DictationInputSource.needsSwitch(languages:["ja"],ascii:false))
check(!DictationInputSource.needsSwitch(languages:["ja","en"],ascii:true))
check(!DictationInputSource.needsSwitch(languages:["en"],ascii:true))
check(!DictationInputSource.needsSwitch(languages:["ko"],ascii:false))
check(DictationKey(102, modifiers:[]) == .inputSource)
check(DictationKey(104, modifiers:[]) == .inputSource)

// A cancelled or edited segment must not reappear in the next field or command.
var cancelled = DictationFlow()
cancelled.accept(.preview, "前の欄")
cancelled.cut(written: "", uncertain: true, transfer: true)
check(cancelled.accept(.boundary, "前の欄の続き") == "")
cancelled.submitTerminal(firstID)
cancelled.accept(.boundary, "新しいコマンド")
check(cancelled.terminalResult?.text == "新しいコマンド")
cancelled.restart()
check(cancelled.terminalResult == nil && !cancelled.awaitingBoundary && cancelled.visible.isEmpty)
check(cancelled.accept(.final, "停止時の転記") == "停止時の転記")

check(Context.screenTerms("これは Menu Bar Shelf です") == ["Menu Bar Shelf","Menu","Bar","Shelf"])
check(!Context.screenTerms("Menu Bar\nShelf").contains("Menu Bar Shelf"))

_ = NSApplication.shared
let rescuedDraft = Draft()
rescuedDraft.update("編集中の下書き")
rescuedDraft.finishing()
rescuedDraft.recover(fallback: "確定済みの一部")
precondition(rescuedDraft.value == "編集中の下書き")
var failedFinal = DictationFlow()
failedFinal.accept(.preview, "テスト用の下書き")
let previewBeforeFailure = failedFinal.recoveryPreview
failedFinal.accept(.final, nil)
check(failedFinal.failed)
rescuedDraft.update("")
rescuedDraft.recover(fallback: previewBeforeFailure)
check(rescuedDraft.value == "テスト用の下書き")
rescuedDraft.dismiss()
print("Draft survives recognition failure")

// No keyboard events leave this test. The recognizer may still be returning
// a preview when the user presses Enter.
let enterTap = LiveReturn()
var liveFlow = DictationFlow()
var returnCount = 0
var cancellations = 0
enterTap.canBegin = { true }
enterTap.onReturn = { id in
    liveFlow.submitTerminal(id)
    returnCount += 1
}
enterTap.onCancel = { cancellations += 1 }
liveFlow.accept(.commit, "設定を")
liveFlow.accept(.preview,"かえて")
check(enterTap.receive(plain:true,repeating:false))
check(enterTap.receive(plain:true,repeating:true))
check(enterTap.receive(plain:true,repeating:false))
check(returnCount == 1 && liveFlow.awaitingBoundary)
check(liveFlow.accept(.preview,"変更して") == nil)
liveFlow.accept(.boundary,"変更してください。")
let submitted = liveFlow.terminalResult!
check(submitted.text == "設定を変更してください。")
check(enterTap.take(submitted.id) && !enterTap.take(submitted.id))
check(liveFlow.accept(.preview,"次の発話") == "次の発話")
check(enterTap.receive(plain:true,repeating:false))
check(!enterTap.receive(plain:false,repeating:false))
check(cancellations == 1)
liveFlow.accept(.boundary,"次の発話です。")
check(!enterTap.take(liveFlow.terminalResult!.id))
check(enterTap.receive(plain:true,repeating:false))
liveFlow.accept(.boundary,nil)
check(liveFlow.terminalResult?.text == nil)
enterTap.stop()
check(!enterTap.pending)
enterTap.canBegin = { false }
check(!enterTap.receive(plain:true,repeating:false))
print("Live Return boundary, duplicate suppression, cancellation and continued dictation OK")

var screen = ScreenVocabulary()
let label = "Koeの検証用アプリで自己署名と権限を確認。GitHub Actions"
screen.add(label,english:Context.screenTerms(label))
screen.add(label,english:Context.screenTerms(label))
check(screen.hints.contains("自己署名") && screen.hints.contains("検証用"))
check(screen.hints.contains("GitHub Actions") && screen.english.contains("Koe"))
check(!screen.english.contains("自己署名"))
check(Set(screen.hints).count == screen.hints.count)
let earlier = screen.hints
screen.add("https://example.com/秘密情報",english:["example"])
screen.add("secret@example.com",english:["secret"])
check(earlier == screen.hints)
check(screen.hints.count <= 28 && !screen.hints.contains(label))
print("Screen vocabulary extraction, limits and exclusions OK")

var audioGate = Segments()
var pauseFlow = DictationFlow()
check(!audioGate.hasSpeech && !pauseFlow.hasPreview)
let frame = [Float](repeating:0,count:1600)
frame.withUnsafeBufferPointer { audioGate.append($0,rms:0,rate:16000) }
check(!audioGate.hasSpeech)
frame.withUnsafeBufferPointer { audioGate.append($0,rms:0.02,rate:16000) }
check(audioGate.hasSpeech)
pauseFlow.accept(.preview,"入力中")
check(pauseFlow.hasPreview)
pauseFlow.accept(.commit,"入力済み")
check(!pauseFlow.hasPreview)
audioGate.boundary()
_ = audioGate.next(rate:16000,stopping:false,preview:false)
check(!audioGate.hasSpeech)
print("Idle and uncommitted Return paths OK")

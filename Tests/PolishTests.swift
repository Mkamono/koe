import Foundation
@main struct PolishTests {
    @MainActor static func main() async throws {
        let a = "きょうはあさからみずをたくさんのみました。"
        let b = "今日は朝から水をたくさん飲みました。"
        let c = "まだリリースはしなくていいよ。"
        precondition(Polish.checked(a,b) == b)
        precondition(Polish.checked(c,"今すぐリリースしてください。") == c)
        precondition(Polish.checked("明日は12時です。","明日は13時です。") == "明日は12時です。")
        precondition(Polish.checked(a,"I drank a lot of water today.") == a)
        let opinion = "設定画面がちょっと複雑すぎる気がするんだよね。"
        precondition(Polish.polite("あの、今作ってるアプリなんだけど、画面が重いです。") == "今作っているアプリなのですが、画面が重いです。")
        let mild = "設定画面が少し複雑に感じます。"
        precondition(Polish.checked(opinion,"設定画面が複雑すぎます。") == opinion)
        precondition(Polish.checked(opinion,mild) == mild)
        precondition(Polish.polite(opinion) == mild)
        precondition(Polish.polite("あと、今ある機能は消さないでね。") == "既存の機能はそのまま残してください。")
        precondition(Polish.polite("修正してほしい。まだ公開しないでね。") == "修正してください。まだ公開しないでください。")
        for text in ["この画面は複雑すぎます。","変更してほしいですか？","「消さないでね」と書いて。","まだ公開しないでね、と伝えて。"] {
            precondition(Polish.polite(text) == text)
        }
        let attempt = "音声入力を試してみます。"
        precondition(Polish.checked(attempt,"音声入力をお試しください。") == attempt)
        let inquiry = "レポートは送信されますか？まだ試していません。"
        precondition(Polish.checked(inquiry,"送付は可能です。詳細は提供できません。") == inquiry)
        precondition(Polish.checked("登録したら通知が届くんですかね。","登録したら通知が届きます。") == "登録したら通知が届くんですかね。")
        precondition(Polish.checked("登録したら通知が届くんですかね。","登録したら通知が届くのでしょうか？") == "登録したら通知が届くのでしょうか？")
        precondition(Polish.unfinished("変換が完了してから。"))
        precondition(Polish.corrected("変換が完了してから。送られますか？") == "変換が完了してから送られますか？")
        let joined = Polish { input in
            precondition(input == "変換が完了してから送られますか？")
            return "変換が完了してから送信されますか？"
        }
        joined.append("変換が完了してから。")
        joined.append("送られますか？")
        await withCheckedContinuation { cont in
            joined.finish("変換が完了してから。送られますか？") { result in
                precondition(result == "変換が完了してから送信されますか？")
                cont.resume()
            }
        }
        let hints = ["自己署名","検証用","権限"]
        let contextLine = "自己証明で権限を付け直す必要がありますか？"
        let ambiguous = "いくら研修とはいえ面倒です。"
        precondition(Polish.contextual(contextLine,previous:"",hints:[]) == contextLine)
        precondition(Polish.contextual(ambiguous,previous:"",hints:hints) == ambiguous)
        let screenQueue = Polish { _ in nil }
        screenQueue.hints = hints
        screenQueue.append(contextLine)
        screenQueue.append(ambiguous)
        await withCheckedContinuation { cont in
            screenQueue.finish(contextLine+ambiguous) { value in
                precondition(value == "自己署名で権限を付け直す必要がありますか？いくら検証用とはいえ面倒です。")
                cont.resume()
            }
        }
        precondition(Polish.checked("新人研修を実施します。","新人検証用を実施します。") == "新人研修を実施します。")
        let disabled = Polish { _ in try? await Task.sleep(nanoseconds:20_000_000); return nil }
        disabled.hints = hints
        disabled.append(contextLine)
        disabled.hints = []
        await withCheckedContinuation { cont in
            disabled.finish(contextLine) { value in precondition(value == contextLine); cont.resume() }
        }
        let question = "原因はよくわかんないんだけど、1回調べてもらえるかなぁ。"
        let politeQuestion = "原因はよく分かりませんが、1回調べてもらえますか？"
        precondition(Polish.polite(Polish.checked(question,"原因について調べていただけますか。")) == politeQuestion)
        precondition(Polish.polite(question) == politeQuestion)
        precondition(Polish.polite("資料を読んでもらえるかな？あと、確認してほしい。") == "資料を読んでもらえますか？あと、確認してください。")
        precondition(Polish.polite("調べてもらえるかなと思います。") == "調べてもらえるかなと思います。")
        precondition(Polish.checked("2回確認してもらえるかな？","2回確認をお願いします。") == "2回確認してもらえるかな？")
        let meeting = "あと、明日の会議なんですけど、午前10時じゃなくてで、午後2時に変更してください。"
        let clean = "あと、明日の会議なんですけど、午後2時に変更してください。"
        precondition(Polish.corrected(meeting) == clean)
        precondition(Polish.corrected("火曜日、いや、水曜日にお願いします。") == "水曜日にお願いします。")
        precondition(Polish.corrected("10時じゃなくて11時、いや、12時に。") == "12時に。")
        precondition(Polish.checked(clean,"明日の会議は午前2時に変更してください。") == clean)
        for unchanged in ["午前10時から午後2時まで","火曜日と水曜日","10時じゃなくて2時間","午後3時じゃなくて4時","10時じゃなくて木曜日","10時と11時の両方です。"] {
            precondition(Polish.corrected(unchanged) == unchanged, unchanged)
        }
        let withdrawn = "あまり使わない項目を非表示にするというか、"
        let replacement = "いや、やっぱり詳細設定の中に移動してほしいかな。"
        let resolved = "あまり使わない項目を詳細設定の中に移動してほしいかな。"
        let options = "あまり使わない項目は非表示にするか、詳細設定の中に移動してほしいです。"
        precondition(Polish.corrected(withdrawn+replacement) == resolved)
        precondition(Polish.corrected(withdrawn+"いや、やっぱり") == withdrawn+"いや、やっぱり")
        precondition(Polish.corrected(options) == options)
        precondition(Polish.checked(options,resolved) == options)
        precondition(Polish.checked(resolved,options) == resolved)
        precondition(Polish.corrected("資料を削除するというか、いや、別のフォルダに保存してください。") == "資料を別のフォルダに保存してください。")
        precondition(Polish.corrected("画面が、なんていうか、複雑です。") == "画面が、複雑です。")
        let paused = Polish { _ in "あまり使わない項目を非表示にしてください。" }
        paused.append(withdrawn)
        try await Task.sleep(nanoseconds:50_000_000)
        precondition(paused.preview(withdrawn+replacement) == resolved)
        let split = Polish { _ in nil }
        split.append("午前10時。")
        split.append("じゃなくて、午後2時にしてください。")
        await withCheckedContinuation { cont in
            split.finish("午前10時。じゃなくて、午後2時にしてください。") { value in
                precondition(value == "午後2時にしてください。")
                cont.resume()
            }
        }
        let live = Polish { _ in b }
        var changed = false
        live.onChange = { changed = true }
        precondition(live.preview(meeting) == clean)
        precondition(live.preview("まだ本番にはデフロイしないでください。") == "まだ本番にはデプロイしないでください。")
        live.append(a)
        try await Task.sleep(nanoseconds:50_000_000)
        precondition(changed && live.preview(a+meeting) == b+clean)
        precondition(live.preview(a+"話し途中") == b+"話し途中")
        precondition(live.preview("別の欄") == "別の欄")
        let slow = Polish { raw in
            if raw == a { return b }
            try? await Task.sleep(nanoseconds:500_000_000)
            return "リリースはまだ不要です。"
        }
        slow.append(a)
        try await Task.sleep(nanoseconds:50_000_000)
        slow.append(c)
        var calls = 0
        slow.finish(a+c,timeout:0.04) { result in
            precondition(result == b+c)
            calls += 1
        }
        try await Task.sleep(nanoseconds:120_000_000)
        precondition(calls == 1 && slow.timedOut)
        precondition(!joined.timedOut)
        let stale = Polish { _ in b }
        stale.append(a)
        stale.finish("手で編集") { precondition($0 == "手で編集") }
        let cancelled = Polish { _ in b }
        cancelled.append(a)
        cancelled.finish(a) { _ in fatalError() }
        cancelled.cancel()
        try await Task.sleep(nanoseconds:30_000_000)
        print("Polish tests OK")
    }
}

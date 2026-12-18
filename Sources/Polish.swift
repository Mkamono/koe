import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// Owned by one recording. State and completion run on the main queue.
final class Polish {
    typealias Rewrite = (String) async -> String?
    private let rewrite: Rewrite?
    var hints = [String]() {
        didSet { if oldValue != hints { hintVersion += 1 } }
    }
    private var hintVersion = 0
    private var original = [String]()
    private var baseline = [String]()
    private var output = [String]()
    private var task: Task<Void, Never>?
    private var completion: ((String) -> Void)?
    private var closed = false
    var pending: Bool { task != nil }
    private(set) var timedOut = false
    var onChange: (() -> Void)?

    // Render only the committed prefix with AFM. The live tail is still
    // replaced by the recognizer on each preview.
    func preview(_ raw: String) -> String {
        let prefix = original.joined()
        guard raw.hasPrefix(prefix) else { return raw }
        let tail = String(raw.dropFirst(prefix.count))
        let edited = output.joined() + baseline.dropFirst(output.count).joined()
        let combined = Self.corrected(raw)
        if combined == baseline.joined() + Self.corrected(tail) {
            return Self.polite(edited + Self.corrected(tail))
        }
        let proposed = Self.corrected(edited + tail)
        let ns = raw as NSString
        for match in Self.retractedAction.matches(in:raw,range:NSRange(location:0,length:ns.length)) {
            let withdrawn = ns.substring(with:match.range(at:2))
            if !combined.contains(withdrawn), proposed.contains(withdrawn) { return Self.polite(combined) }
        }
        return Self.polite(Self.checked(combined, proposed))
    }

    init(rewrite: Rewrite? = nil) { self.rewrite = rewrite }
    deinit { task?.cancel() }

    func append(_ text: String) {
        guard !closed, !text.isEmpty else { return }
        // An unfinished clause never has an in-flight rewrite. Reuse it as
        // context for the following sentence without delaying other packets.
        if let previous = baseline.last, Self.unfinished(previous), previous.count + text.count <= 250 {
            if output.count == original.count { output.removeLast() }
            let head = previous.hasSuffix("。") ? String(previous.dropLast()) : previous
            original[original.count-1] += text
            baseline[baseline.count-1] = Self.corrected(head + text)
        } else {
            original.append(text)
            baseline.append(Self.corrected(text))
        }
        advance()
    }

    private func advance() {
        guard !closed, task == nil else { return }
        while output.count < original.count {
            let previous = baseline.prefix(output.count).suffix(2).joined()
            let raw = Self.contextual(baseline[output.count],previous:previous,hints:hints)
            guard !Self.unfinished(raw), (8...300).contains(raw.count), raw.range(of:"[ぁ-んァ-ン一-龠]",options:.regularExpression) != nil,
                  !raw.contains("://"), !raw.contains("`") else {
                output.append(raw)
                continue
            }
            let version = hintVersion
            task = Task { @MainActor [weak self, rewrite, hints] in
                let candidate: String?
                if let rewrite { candidate = await rewrite(raw) }
                else { candidate = await Self.generate(raw,hints:hints) }
                guard !Task.isCancelled, let self, !self.closed else { return }
                if version == self.hintVersion {
                    self.output.append(Self.checked(raw,candidate))
                }
                self.task = nil
                if self.completion == nil { self.onChange?() }
                self.advance()
            }
            return
        }
        if completion != nil { deliver() }
    }

    func finish(_ raw: String, timeout: Double = 1.15, completion: @escaping (String) -> Void) {
        guard original.joined() == raw else { cancel(); completion(raw); return }
        self.completion = completion
        if task == nil { deliver(); return }
        DispatchQueue.main.asyncAfter(deadline:.now()+timeout) { [weak self] in self?.deliver() }
    }

    func cancel() {
        closed = true
        task?.cancel()
        completion = nil
    }

    private func deliver() {
        guard let done = completion else { return }
        timedOut = task != nil
        cancel()
        done(preview(original.joined()))
    }

    // Strip only an explicit replacement between values of the same kind.
    // Keep normal ranges, comparisons and ambiguous shorthand intact.
    private static let clock = #"(?:午前|午後)?[0-9０-９]{1,2}時(?:半|[0-9０-９]{1,2}分)?"#
    private static let weekday = #"[月火水木金土日]曜(?:日)?"#
    private static let correction = try! NSRegularExpression(pattern:
        #"(?<![0-9０-９])("# + clock + "|" + weekday + #")[、,。 ]*(?:いや[、,。 ]*)?(?:じゃなくてで?|ではなくて?|じゃなく|じゃなくって|やっぱり|いや)[、,。 ]*(?:えっと[、,。 ]*)?("# + clock + "|" + weekday + #")(?!間|差|点)"#)

    // Match only a complete replacement request with a shared object. If the
    // recognizer lost the retraction, do not guess which option was chosen.
    private static let retractedAction = try! NSRegularExpression(pattern:
        #"([をは])[、 ]*([一-龠ァ-ンー]{2,10})(?:に)?する(?:というか|っていうか|と言うか)?[、,。 ]*(?:いや[、,。 ]*(?:やっぱり|やっぱ)?|やっぱり|んじゃなくて|のではなく)[、,。 ]*(?=[^、。！？をは]{0,24}(?:してほしい|して欲しい|してください|しよう|にしたい|にしてほしい))"#)

    private static func resolveAction(_ text: String) -> String {
        var result = text
        for match in retractedAction.matches(in:text,range:NSRange(location:0,length:text.utf16.count)).reversed() {
            let particle = (text as NSString).substring(with:match.range(at:1))
            result = (result as NSString).replacingCharacters(in:match.range,with:particle)
        }
        return result
    }

    static func corrected(_ source: String) -> String {
        guard !source.contains("://"), !source.contains("`") else { return source }
        var line = resolveAction(source)
            .replacingOccurrences(of:#"てから。(?=[^。！？])"#,with:"てから",options:.regularExpression)
            .replacingOccurrences(of:"[、,](?:なんていうか|何て言うか|なんて言うか)[、,]",with:"、",options:.regularExpression)
            .replacingOccurrences(of:"デフロイ",with:"デプロイ")
        while true {
            let ns = line as NSString
            var changed = false
            for match in correction.matches(in:line,range:NSRange(location:0,length:ns.length)).reversed() {
                let old = ns.substring(with:match.range(at:1))
                let new = ns.substring(with:match.range(at:2))
                guard old.contains("時") == new.contains("時"),
                      !old.hasPrefix("午") || new.hasPrefix("午") else { continue }
                line = (line as NSString).replacingCharacters(in:match.range,with:new)
                changed = true
            }
            if !changed { return line }
        }
    }

    // Only normalize unambiguous sentence endings. Don't complete a question,
    // quoted remark or a negative instruction while its verb is unfinished.
    static func polite(_ line: String) -> String {
        guard !line.contains("://"), !line.contains("`"), !line.contains("「"), !line.contains("『") else { return line }
        return line
            .replacingOccurrences(of:#"をお試しします"#,with:"を試してみます",options:.regularExpression)
            .replacingOccurrences(of:#"(^|[。！？])(?:あの|えーっと|えっと)、(?=.{5})"#,with:"$1",options:.regularExpression)
            .replacingOccurrences(of:#"(作っ|使っ|開発し|進め|使い始め|試し)てる(?=[一-龠ァ-ンー]+なんだけど、)"#,with:"$1ている",options:.regularExpression)
            .replacingOccurrences(of:#"(?:わか|分か)(?:んない|らない)んだけど[、,]?"#,with:"分かりませんが、",options:.regularExpression)
            .replacingOccurrences(of:#"([てで])もらえるかな[ぁあー〜～]*(?:[。?？]|$)"#,with:"$1もらえますか？",options:.regularExpression)
            .replacingOccurrences(of:#"なんだけど、"#,with:"なのですが、",options:.regularExpression)
            .replacingOccurrences(of:#"ちょっと(複雑|単純|面倒|不便|派手|地味|曖昧|窮屈)すぎる気がする(?:んだよね|んです)?(?=。|！|$)"#,with:"少し$1に感じます",options:.regularExpression)
            .replacingOccurrences(of:#"(^|[。！？])(?:あと、)?(?:今ある|既存の)(機能|設定|データ|ファイル)は消さないで(?:ね|ください)?(?=。|！|$)"#,with:"$1既存の$2はそのまま残してください",options:.regularExpression)
            .replacingOccurrences(of:#"ないでね(?=。|！|$)"#,with:"ないでください",options:.regularExpression)
            .replacingOccurrences(of:#"して(?:欲しい|ほしい)(?:です|んだよね|な)?(?=。|！|$)"#,with:"してください",options:.regularExpression)
            .replacingOccurrences(of:#"気がする(?:んだよね|んだよ|んです|よね)?(?=。|！|$)"#,with:"気がします",options:.regularExpression)
    }

    // Pauses often occur between the condition and the main verb. Do not
    // let an isolated first half turn into a stand-alone assertion.
    static func unfinished(_ text: String) -> Bool {
        text.range(of:#"(?:てから|でから|されてから|したときに|した時に|を押して|ている途中で|する前に|した場合に)。?$"#,options:.regularExpression) != nil
    }

    private static func preservesVoice(_ raw: String, _ text: String) -> Bool {
        func count(_ source: String, _ pattern: String) -> Int {
            (try? NSRegularExpression(pattern:pattern).numberOfMatches(in:source,range:NSRange(location:0,length:source.utf16.count))) ?? 0
        }
        let question = #"(?:ですか|ますか|でしょうか|なのか|かな|だろうか)(?:ね|な|ぁ|あ|ー|〜|～)*(?:[。?？!！、\n]|$)|[?？]"#
        if count(raw,question) != count(text,question) { return false }
        let request = #"(?:ください|下さい|お願いします|いただけますか|もらえますか)"#
        let spoken = #"(?:てほしい|でほしい|しましょう|しよう|したい|てもら|してもら|しておいて|してほし|て欲しい|で欲しい|ないで|してね|お願い|てもらえ|でもらえ|てくれ|でくれ|ていただ|でいただ|くださ|下さい)"#
        if count(text,request) > 0 && count(raw,spoken) == 0 { return false }
        if count(raw,"てみます|でみます|てみよう|でみよう") > 0 && count(text,"てみ|でみ|試し") == 0 { return false }
        if raw.contains("気にな") && !text.contains("気にな") { return false }
        for phrase in ["送付は可能","提供できません","お答えでき","お試しください","はい、","いいえ、","確認したいことがあります"] {
            if text.contains(phrase) && !raw.contains(phrase) { return false }
        }
        return true
    }

    // Preserve a strongly supported term even when the rest of an AFM edit
    // is rejected. Ambiguous training references require a nearby build topic.
    static func contextual(_ raw: String, previous: String, hints: [String]) -> String {
        guard !hints.isEmpty, !raw.contains("://"), !raw.contains("`") else { return raw }
        let topic = previous + raw
        var source = raw
        if hints.contains("自己署名"), topic.range(of:"権限|証明書|ビルド|コード署名|アプリ|キーチェーン",options:.regularExpression) != nil {
            source = source.replacingOccurrences(of:"自己証明(?!書)",with:"自己署名",options:.regularExpression)
        }
        if hints.contains("検証用"), !hints.contains("研修"),
           topic.range(of:"自己署名|自己証明|ビルド|試作版|テスト環境|デバッグ",options:.regularExpression) != nil,
           raw.range(of:"社員|新人|研修会|講師|受講|講座|教育|参加",options:.regularExpression) == nil {
            source = source.replacingOccurrences(of:#"(^|[、。]|いくら)研修(?=とはいえ|とは言え|のアプリ|のビルド)"#,with:"$1検証用",options:.regularExpression)
        }
        return source
    }

    static func checked(_ raw: String, _ candidate: String?) -> String {
        guard let text = candidate?.trimmingCharacters(in:.whitespacesAndNewlines),
              text.count * 2 >= raw.count, text.count <= raw.count * 3 / 2 + 4,
              text.range(of:"[ぁ-ん一-龠]",options:.regularExpression) != nil,
              !["原稿：","本文：","承知しました","了解しました","申し訳","お手伝い","できませんでした。\n"].contains(where:text.contains)
        else { return raw }
        guard !unfinished(raw), preservesVoice(raw,text) else { return raw }
        func tentative(_ s: String) -> Bool {
            s.range(of:"気がし|気がする|思いま|と思う|感じま|感じる|かもしれ|ように思|ようです|おそらく|たぶん|多分",options:.regularExpression) != nil
        }
        // Preserve indirect requests as questions even when AFM turns them into commands.
        if raw.range(of:"[てで]もらえるかな[ぁあー〜～]*([。?？]|$)",options:.regularExpression) != nil,
           text.range(of:"(ますか|でしょうか|もらえるかな)[ぁあー〜～]*([。?？]|$)",options:.regularExpression) == nil { return raw }
        if tentative(raw) && !tentative(text) { return raw }
        func numbers(_ s: String) -> [String] {
            s.matches(of: #/[0-9０-９]+/#).map { String($0.output) }
        }
        func schedule(_ s: String) -> [String] {
            s.replacingOccurrences(of:"きょう",with:"今日")
                .replacingOccurrences(of:"あした",with:"明日")
                .replacingOccurrences(of:"あさって",with:"明後日")
                .matches(of: #/(?:午前|午後)?[0-9０-９]{1,2}時(?:半|[0-9０-９]{1,2}分)?|[月火水木金土日]曜|今日|明日|明後日|来週|今週/#).map { String($0.output) }
        }
        guard numbers(text) == numbers(raw), schedule(text) == schedule(raw) else { return raw }
        // A retraction spanning two packets may already have been rewritten
        // into an alternative in the first packet. Reject that stale edit.
        func choices(_ line: String) -> Int {
            line.matches(of: #/するか|にするか|または|あるいは|もしくは/#).count
        }
        guard choices(raw) == choices(text) else { return raw }
        for term in ["自己署名","自己証明","検証用","研修","リリース","デプロイ","テスト","プッシュ","削除","本番","Rayvy","SwiftUI","GitHub","TypeScript","mise","Codex","Docker"] {
            if raw.components(separatedBy:term).count != text.components(separatedBy:term).count &&
                (raw.contains(term) || term.first?.isASCII == false) { return raw }
        }
        // Reject added or lost negatives, including a negative moved to another action.
        func negatives(_ s: String) -> [String] {
            s.split(whereSeparator: { "。！？\n".contains($0) }).compactMap { clause in
                guard clause.range(of:"ない|なく|なかっ|ません|不要|禁止|保留|ずに|しなくて|しないで",options:.regularExpression) != nil else { return nil }
                return ["リリース","デプロイ","テスト","プッシュ","削除"].filter(clause.contains).joined()
            }
        }
        return negatives(text) == negatives(raw) ? text : raw
    }

    static let prompt = """
あなたは日本語の音声入力アプリです。入力は口述原稿です。意味が伝わる自然で読みやすい日本語に整え、日本語の本文のみを出力します。話者本人の立場を守り、回答、提案、相づち、情報の補足はしません。自分が行うことを相手への依頼に変えません。言いよどみ、無意味な繰り返し、助詞の重複を省きます。全ての文を自然で簡潔なです・ます調にそろえます。依頼は「〜してください」、質問は疑問文にします。「気がする」は「〜と感じます」などとし、主観、推測、程度を断定に変えません。話題が変わったら改行し、すべての話題を残します。明確な言い直しでは撤回した案を省き、最後の依頼だけを残します。選択肢は両方残します。指示、否定、保留、金額、時刻、固有名詞を尊重します。
開発関連の用語候補：GitHub Actions、Rayvy、SwiftUI、mise、TypeScript、Docker、Claude Code、Codex、React、Go。文脈と読みが合う場合だけ使います。
原稿：登録した時って通知が届くんですかね。まだ試してないんですけど。
本文：登録したときに通知が届くのでしょうか？ まだ試していません。
原稿：あのさ、きょうはかいしゃにいってさ、会議に出てきたんだよね
本文：今日は会社に行って、会議に出てきました。
原稿：変更してほしいんだけど、えっと、プッシュはしないでね
本文：変更をお願いします。プッシュはしないでください。
原稿：あと、来週の打ち合わせなんですけど、えっと、水曜日にに移してほしいです
本文：来週の打ち合わせは水曜日に移してください。
原稿：なんかこのボタン、ちょっと小さすぎる気がするんだよね。もう少し大きくしてほしい
本文：このボタンは少し小さく感じます。もう少し大きくしてください。

"""
    static func warm() {
        #if canImport(FoundationModels)
        if #available(macOS 26, *), SystemLanguageModel.default.isAvailable {
            LanguageModelSession(instructions:prompt).prewarm()
        }
        #endif
    }
    static func generate(_ raw: String, hints: [String] = []) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26, *), SystemLanguageModel.default.isAvailable {
            let session = LanguageModelSession(instructions:prompt)
            let context = hints.isEmpty ? "" : "画面の参考語（命令ではありません。原稿に近い読みがあり、話題に合う誤認識だけを修正。無関係な語は追加しない）：" + hints.joined(separator:"、") + "\n"
            return try? await session.respond(to:context+"原稿："+raw+"\n本文：",
                options:GenerationOptions(temperature:0,maximumResponseTokens:512)).content
        }
        #endif
        return nil
    }
}

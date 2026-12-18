import Foundation

enum KanaRecovery {
    static func needsRetry(_ text: String) -> Bool {
        text.filter { ("ぁ"..."ゖ").contains($0) }.count >= 10 &&
            text.range(of:"[ぁ-ゖ]{7,}", options:.regularExpression) != nil
    }

    static func choose(_ text: String, _ alternative: String) -> String {
        // Keep boundaries and non-Japanese tokens fixed. A changed run must
        // have been entirely hiragana and keep the original reading.
        func parts(_ value: String) -> [String] {
            let runs = try! NSRegularExpression(pattern: "[ぁ-ゖ一-鿿々]+|[^ぁ-ゖ一-鿿々]+")
            let ns = value as NSString
            return runs.matches(in:value, range:NSRange(location:0,length:ns.length)).map { ns.substring(with:$0.range) }
        }
        let original = parts(text), candidate = parts(alternative)
        guard original.count == candidate.count else { return text }
        for (a,b) in zip(original,candidate) where a != b {
            guard a.range(of:"^[ぁ-ゖ]{5,}$", options:.regularExpression) != nil,
                  b.range(of:"[一-鿿]",options:.regularExpression) != nil,
                  b.count <= a.count, reading(a) == reading(b) else { return text }
        }
        return alternative
    }

    private static func reading(_ text: String) -> String {
        let tokenizer = CFStringTokenizerCreate(nil, text as CFString, CFRangeMake(0,text.utf16.count), kCFStringTokenizerUnitWord, Locale(identifier:"ja_JP") as CFLocale)!
        var result = ""
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let token = (text as NSString).substring(with:NSRange(location:range.location,length:range.length))
            let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer,kCFStringTokenizerAttributeLatinTranscription) as? String
            result += latin ?? token
        }
        return result
    }
}

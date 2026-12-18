import Foundation

// Only short lexical candidates leave the window scan. Never send labels,
// links, arbitrary prose, identifiers with digits, or instructions to the model.
struct ScreenVocabulary {
    private(set) var english = [String]()
    private var counts = [String:Int]()
    private var order = [String]()
    private var seenEnglish = Set<String>()
    private static let token = try! NSRegularExpression(pattern:
        #"(?<![一-龠々])[一-龠々]{2,10}(?![一-龠々])|(?<![ァ-ヶー])[ァ-ヶー]{3,16}(?![ァ-ヶー])"#)

    mutating func add(_ label: String, english words: [String]) {
        let text = String(label.prefix(2048))
        guard !text.contains("://"), !text.contains("@"), !text.contains("Bearer "),
              !text.contains("-----BEGIN"), !text.contains("sk-") else { return }
        for word in words where english.count < 80 && seenEnglish.insert(word.lowercased()).inserted {
            english.append(word)
        }
        let ns = text as NSString
        for match in Self.token.matches(in:text,range:NSRange(location:0,length:ns.length)) {
            let term = ns.substring(with:match.range)
            if counts[term] == nil {
                guard order.count < 128 else { continue }
                order.append(term)
            }
            counts[term,default:0] += 1
        }
    }

    var hints: [String] {
        let ranked = order.sorted {
            score($0) > score($1)
        }
        let names = english.filter { $0.count <= 24 && $0.contains(where: { $0.isUppercase }) }
        return Array(ranked.prefix(20)) + Array((names + english.filter { $0 == $0.lowercased() }).prefix(8))
    }

    private func score(_ word: String) -> Int {
        min(counts[word] ?? 0,4) * 2 + min(word.count,5)
    }
}

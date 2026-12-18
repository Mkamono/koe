import Foundation
@main enum KanaTests {
    static func main() {
        for (a,b) in [("きょうはあさからみずをたくさんのみました。","今日は朝から水をたくさん飲みました。"),("おみせにいってコーヒーとサンドイッチをかってきました。","お店に行ってコーヒーとサンドイッチを買ってきました。")] {
            precondition(KanaRecovery.needsRetry(a))
            precondition(KanaRecovery.choose(a,b) == b)
            precondition(KanaRecovery.choose(a,b+"追加") == a)
        }
        let a = "きょうはみずをのみません。"
        for b in ["今日は水を飲みます。","今日はmiseを飲みません。","今日は水を飲みません！"] {
            precondition(KanaRecovery.choose(a,b) == a)
        }
        precondition(!KanaRecovery.needsRetry("ありがとう。"))
        print("Kana checks passed")
    }
}

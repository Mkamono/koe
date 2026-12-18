import Foundation

struct Job: Decodable {
    let preview: Bool
    let audio: Data
    let terms: [String]
}
let readings = ["GitHub Actions":["ギットハブアクションズ"], "GitHub":["ギットハブ"], "SwiftUI":["スウィフトユーアイ","スイフトユーアイ"], "Rayvy":["レイビー"], "TypeScript":["タイプスクリプト"],"Koe":["コエ"]]
@main struct Engine {
    static func main() async throws {
        let asr = try await HaasTranscriber.load(directory: URL(fileURLWithPath:CommandLine.arguments[1]), computeUnits:.cpuAndNeuralEngine)
        try await asr.prepare(windows:[512,1008,2000])
        func reply(_ text:String) {
            FileHandle.standardOutput.write(try! JSONEncoder().encode(text) + Data([10]))
        }
        reply("ready")
        while let line = readLine() {
            do {
                let job = try JSONDecoder().decode(Job.self,from:Data(line.utf8))
                let n = job.audio.count / 4
                if n == 0 { reply(""); continue }
                let samples = job.audio.withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
                let vocab = job.terms.isEmpty ? nil : try Vocabulary(job.terms.map { ($0, readings[$0] ?? []) })
                // Decode the current segment without waiting for future audio. Keep
                // sentence-ending punctuation for the pause or stop result only.
                var text = try await asr.transcribe(samples,mode:"intended",vocabulary:vocab)
                if !job.preview && !job.terms.isEmpty && KanaRecovery.needsRetry(text) {
                    // Small silence changes the end context without changing speech.
                    if let alternate = try? await asr.transcribe(samples + [Float](repeating:0,count:2400), mode:"intended") {
                        text = KanaRecovery.choose(text, alternate)
                    }
                }
                if job.preview {
                    while let last = text.last, "。、,.!?！？".contains(last) { text.removeLast() }
                }
                reply(text)
            } catch {
                FileHandle.standardOutput.write(Data("null\n".utf8))
            }
        }
    }
}

import Foundation

// Accessed under Capture.lock. Each tap buffer is appended exactly once.
struct Segments {
    enum Kind { case preview, commit, boundary, final }
    struct Request {
        let kind: Kind
        let packet: Data
    }
    private var audio = Data()
    // Silence counts as a working microphone, even after a segment was drained.
    private(set) var receivedAudio = false
    private var complete: [(Kind, Data)] = []
    private var quietFrames = 0
    var hasSpeech: Bool { !complete.isEmpty || audio.count / 4 > quietFrames }
    private var quietest: Float = .infinity
    private var cut = 0
    private var sent = 0

    mutating func append(_ samples: UnsafeBufferPointer<Float>, rms: Float, rate: Int) {
        guard !samples.isEmpty else { return }
        receivedAudio = true
        audio.append(samples)
        let frames = audio.count / 4
        quietFrames = rms < 0.006 ? quietFrames + samples.count : 0
        if frames >= 11 * rate && rms <= quietest {
            quietest = rms
            cut = audio.count - 4 * (samples.count / 2)
        }
        // Prefer a pause. In uninterrupted speech use the quietest recent buffer.
        let pause = frames >= 2 * rate && quietFrames >= rate * 2 / 5
        guard pause || frames >= 14 * rate else { return }
        let split = pause ? audio.count : (cut > 0 ? cut : audio.count)
        complete.append((.commit, audio.prefix(split)))
        audio = Data(audio.dropFirst(split))
        quietFrames = 0
        quietest = .infinity
        cut = 0
        sent = 0
    }

    mutating func boundary() {
        complete.append((.boundary, audio))
        audio = Data()
        quietFrames = 0
        quietest = .infinity
        cut = 0
        sent = 0
    }

    mutating func next(rate:UInt32, stopping:Bool, preview:Bool) -> Request? {
        let kind: Kind
        let chunk: Data
        if !complete.isEmpty {
            (kind, chunk) = complete.removeFirst()
        } else if stopping {
            kind = .final
            chunk = audio
            audio = Data()
        } else {
            guard preview, audio.count > sent, audio.count >= Int(rate) else {return nil}
            kind = .preview
            chunk = audio
            // Never cut behind text already shown in a preview.
            sent = audio.count
            quietest = .infinity
            cut = 0
        }
        var packet = [UInt32(chunk.count),rate].withUnsafeBytes { Data($0) }
        packet.append(chunk)
        return Request(kind:kind,packet:packet)
    }
}

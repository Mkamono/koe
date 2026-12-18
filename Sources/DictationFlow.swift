import Cocoa

// Identity lasts only until the corresponding audio boundary is consumed.
final class SubmissionToken {}

struct TerminalReturn {
    private(set) var id: SubmissionToken?
    var pending: Bool { id != nil }

    mutating func begin(_ text: String, repeating: Bool) -> Bool {
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return false }
        return begin(repeating:repeating)
    }

    mutating func begin(repeating: Bool) -> Bool {
        guard !pending, !repeating else { return false }
        id = SubmissionToken()
        return true
    }

    mutating func take() -> Bool {
        defer { id = nil }
        return pending
    }

    static func matches(_ code: Int64, flags: CGEventFlags) -> Bool {
        (code == 36 || code == 76) &&
            flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty
    }
}

enum DictationKey {
    case enter, edit, escape, inputSource, ignore
    init(_ code: UInt16, modifiers: NSEvent.ModifierFlags) {
        switch code {
        case 36, 76: self = .enter
        case 53: self = .escape
        case 102, 104: self = .inputSource // JIS Eisu and Kana
        case 48: self = .ignore // Tab: follow the resulting focus change.
        case 51, 117, 123...126: self = .edit
        default:
            if modifiers.contains(.command) {
                self = [0, 7, 9, 6].contains(code) ? .edit : .ignore
            } else {
                self = modifiers.intersection([.control,.function]).isEmpty ? .edit : .ignore
            }
        }
    }
}

// Each cut has a matching FIFO audio boundary. Responses from before a cut
// may finish later, but must never be rendered in a new input field.
struct DictationFlow {
    private enum Cut {
        case end
        case transfer(written: String, preview: String)
        case terminal(SubmissionToken, preview: String)
    }
    private var cuts: [Cut] = []
    private(set) var terminalResult: (id: SubmissionToken, text: String?)?
    // Enter clears the draft before the recognizer responds. Keep this preview
    // available for manual recovery only, never for terminal submission.
    private(set) var failedSubmission: String?
    var recoveryPreview: String {
        if let failedSubmission { return failedSubmission }
        for case .terminal(_, let preview) in cuts { return preview }
        return visible
    }
    var awaitingBoundary: Bool { !cuts.isEmpty }

    mutating func submitTerminal(_ id: SubmissionToken) {
        cuts.append(.terminal(id, preview: visible))
        visible = ""
    }
    private var committed = ""
    var hasPreview: Bool { visible != committed }
    private(set) var visible = ""
    private(set) var failed = false

    mutating func cut(written: String, uncertain: Bool, transfer: Bool) {
        cuts.append(transfer && !uncertain ? .transfer(written: written, preview: visible) : .end)
        visible = ""
    }

    mutating func restart() { self = DictationFlow() }

    @discardableResult
    mutating func accept(_ kind: Segments.Kind, _ fragment: String?) -> String? {
        terminalResult = nil
        if kind == .preview {
            guard cuts.isEmpty, let fragment, !fragment.isEmpty else { return nil }
            visible = committed + fragment
            return visible
        }
        if let fragment { committed += fragment } else { failed = true }
        if kind == .boundary {
            switch cuts.removeFirst() {
            case .terminal(let id, let preview):
                // Only the worker's corrected boundary result may execute. A missing
                // tail must not submit an earlier, already committed command prefix.
                let missingTail = fragment == "" && preview != committed && preview.hasPrefix(committed)
                let valid = !failed && !missingTail && !committed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if failed && failedSubmission == nil { failedSubmission = preview }
                terminalResult = (id, valid ? committed : nil)
                committed = ""
                return nil
            case .end:
                committed = ""
            case .transfer(let written, let preview):
                let text = committed.isEmpty ? preview : committed
                committed = text.hasPrefix(written) ? String(text.dropFirst(written.count)) : ""
            }
        }
        guard cuts.isEmpty else { return nil }
        visible = committed
        return visible
    }
}

import Cocoa

struct TerminalReturn {
    private(set) var pending = false

    mutating func begin(_ text: String, repeating: Bool) -> Bool {
        guard !pending, !repeating, !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return false }
        pending = true
        return true
    }

    mutating func take() -> Bool {
        defer { pending = false }
        return pending
    }

    static func matches(_ code: Int64, flags: CGEventFlags) -> Bool {
        (code == 36 || code == 76) &&
            flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty
    }
}

enum DictationKey {
    case enter, edit, escape, ignore
    init(_ code: UInt16, modifiers: NSEvent.ModifierFlags) {
        switch code {
        case 36, 76: self = .enter
        case 53: self = .escape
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
    struct Cut {
        let written: String
        let uncertain: Bool
        let transfer: Bool
        let preview: String
    }
    private var cuts: [Cut] = []
    private var committed = ""
    private(set) var visible = ""
    private(set) var recovery = ""
    private(set) var failed = false

    mutating func cut(written: String, uncertain: Bool, transfer: Bool) {
        cuts.append(Cut(written: written, uncertain: uncertain, transfer: transfer, preview: visible))
        visible = ""
    }

    mutating func preserve(_ text: String) {
        guard !text.isEmpty else { return }
        if !recovery.isEmpty { recovery += "\n" }
        recovery += text
    }

    mutating func clearRecovery() { recovery = "" }

    mutating func restart() {
        let saved = recovery
        self = DictationFlow()
        recovery = saved
    }

    @discardableResult
    mutating func accept(_ kind: Segments.Kind, _ fragment: String?) -> String? {
        if kind == .preview {
            guard cuts.isEmpty, let fragment, !fragment.isEmpty else { return nil }
            visible = committed + fragment
            return visible
        }
        if let fragment { committed += fragment } else { failed = true }
        if kind == .boundary {
            let cut = cuts.removeFirst()
            let text = committed.isEmpty ? cut.preview : committed
            committed = ""
            if cut.uncertain || !text.hasPrefix(cut.written) {
                // Corrections to text the user may have edited require manual review.
                preserve(text)
            } else {
                let tail = String(text.dropFirst(cut.written.count))
                if cut.transfer { committed = tail } else { preserve(tail) }
            }
        }
        guard cuts.isEmpty else { return nil }
        visible = committed
        return visible
    }
}

import Cocoa
import Carbon

// Keep the exact mode (including third-party IMEs), not just its language.
final class DictationInputSource {
    private var owner: NSRunningApplication?
    private var original: TISInputSource?
    private var temporaryID: String?
    private var observer: NSObjectProtocol?

    private func property<T>(_ source: TISInputSource, _ key: CFString) -> T? {
        guard let ptr = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(ptr).takeUnretainedValue() as? T
    }

    static func needsSwitch(languages: [String], ascii: Bool) -> Bool {
        !ascii && languages.contains("ja")
    }

    func begin() {
        guard observer == nil, !IsSecureEventInputEnabled(),
              let app = NSWorkspace.shared.frontmostApplication,
              let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let languages: [String] = property(source, kTISPropertyInputSourceLanguages),
              let ascii: Bool = property(source, kTISPropertyInputSourceIsASCIICapable),
              Self.needsSwitch(languages: languages, ascii: ascii),
              let target = TISCopyCurrentASCIICapableKeyboardInputSource()?.takeRetainedValue(),
              let id: String = property(target, kTISPropertyInputSourceID),
              app == NSWorkspace.shared.frontmostApplication,
              TISSelectInputSource(target) == noErr else { return }
        owner = app
        original = source
        temporaryID = id
        let name = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        observer = DistributedNotificationCenter.default().addObserver(
            forName: name, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, !self.stillTemporary else { return }
            // A later change back to ABC is also the user's choice.
            self.relinquish()
        }
    }

    // Pressing Eisu while already in ABC need not produce a notification.
    func relinquish() { original = nil }

    private var stillTemporary: Bool {
        guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let id: String = property(current, kTISPropertyInputSourceID) else { return false }
        return id == temporaryID
    }

    func finish() {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        defer { owner = nil; original = nil; temporaryID = nil }
        guard let original, let owner, !owner.isTerminated, owner == NSWorkspace.shared.frontmostApplication, stillTemporary else { return }
        TISSelectInputSource(original)
    }
}

import Cocoa
import Carbon

private func attribute(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(node, name as CFString, &value)
    return value
}

func secure(_ target: AXUIElement) -> Bool {
    attribute(target,"AXSubrole") as? String == "AXSecureTextField" || IsSecureEventInputEnabled()
}

func focused(_ pid: pid_t) -> AXUIElement? {
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return nil }
    let app = AXUIElementCreateApplication(pid)
    guard let v = attribute(app,"AXFocusedUIElement") ?? attribute(AXUIElementCreateSystemWide(),"AXFocusedUIElement"),
          CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
    let el = v as! AXUIElement
    var actual: pid_t = 0
    guard AXUIElementGetPid(el,&actual) == .success, actual == pid else { return nil }
    return el
}

enum InputMode {
    case live, terminal

    init(bundleID: String?) {
        self = bundleID == "com.apple.Terminal" ? .terminal : .live
    }

    func accepts(final: Bool, selected: Bool) -> Bool {
        self == .terminal ? final && !selected : final || !selected
    }

    func payload(_ text: String) -> String {
        guard self == .terminal else { return text }
        // Never send Return, Tab, Escape or other terminal controls.
        return text.components(separatedBy: .controlCharacters.union(.newlines)).joined(separator:" ")
    }
}

// Chromium debounces enhanced UI requests for two seconds. Repeating the
// request on every draft focus poll would keep postponing activation.
struct AccessibilityRequests {
    private var last: [pid_t: TimeInterval] = [:]
    private var cached: (pid: pid_t, url: URL?, key: String?)?

    static func attribute(bundle: String?, url: URL?) -> String? {
        switch bundle {
        case "com.vivaldi.Vivaldi", "com.google.Chrome", "org.chromium.Chromium",
             "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser":
            return "AXEnhancedUserInterface"
        case "com.tinyspeck.slackmacgap", "com.anthropic.claudefordesktop":
            return "AXManualAccessibility"
        default:
            guard let framework = url?.appendingPathComponent("Contents/Frameworks/Electron Framework.framework"),
                  FileManager.default.fileExists(atPath: framework.path) else { return nil }
            return "AXManualAccessibility"
        }
    }

    mutating func request(bundle: String?, url: URL? = nil, pid: pid_t, now: TimeInterval) -> String? {
        // Draft polling should not probe the filesystem every 150 ms.
        if cached?.pid != pid || cached?.url != url {
            cached = (pid, url, Self.attribute(bundle: bundle, url: url))
        }
        guard let key = cached?.key else { return nil }
        if let previous = last[pid], now - previous < 10 { return nil }
        last = last.filter { now - $0.value < 10 }
        last[pid] = now
        return key
    }
}

final class Insertion {
    private static var requests = AccessibilityRequests()

    static func prepare(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              !IsSecureEventInputEnabled(), AXIsProcessTrusted(),
              let key = requests.request(bundle: app.bundleIdentifier, url: app.bundleURL, pid: pid,
                                         now: ProcessInfo.processInfo.systemUptime) else { return }
        // Vivaldi can return attributeUnsupported even when activation started.
        // Only bind after the usual focus, role and selection checks succeed.
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), key as CFString, kCFBooleanTrue)
    }

    let mode: InputMode
    let pid: pid_t
    private var element: AXUIElement?
    var hasDestination: Bool { element != nil && !stopped }
    var stillFocused: Bool { !stopped && matches(anchor + written.utf16.count,initialLength,written) }
    var hasSelection: Bool { initialLength > 0 }
    var updating: Bool { busy }
    private(set) var unverified = false
    func cancel() {
        stopped = true
        pending = nil
    }
    private var anchor = 0
    private var initialLength = 0
    private(set) var written = ""
    private(set) var stopped = false
    private var busy = false
    private var pending: (()->Void)?
    init(_ pid: pid_t) {
        self.pid = pid
        mode = InputMode(bundleID:NSRunningApplication(processIdentifier:pid)?.bundleIdentifier)
        if let node = focused(pid), secure(node) { stopped = true }
        bind()
        if !stopped, element == nil, let app = NSRunningApplication(processIdentifier: pid) {
            Self.prepare(app)
        }
    }
    private func bind() {
        guard element == nil, !stopped, let node = focused(pid),
              !secure(node), let r = selection(node), r.location >= 0 else { return }
        guard let role = attribute(node,"AXRole") as? String,
              ["AXTextArea","AXTextField","AXComboBox","AXSearchField"].contains(role) else { return }
        var writable:DarwinBoolean = false
        let canSet = AXUIElementIsAttributeSettable(node,"AXSelectedTextRange" as CFString,&writable)
        if canSet == .success && !writable.boolValue { return }
        if attribute(node,"AXEnabled") as? Bool == false { return }
        element = node
        anchor = r.location
        initialLength = r.length
    }
    private func selection(_ el: AXUIElement) -> CFRange? {
        guard let v = attribute(el,"AXSelectedTextRange"), CFGetTypeID(v)==AXValueGetTypeID() else { return nil }
        var range = CFRange()
        return AXValueGetValue(v as! AXValue,.cfRange,&range) ? range : nil
    }
    private func matches(_ location: Int,_ length: Int, _ text:String) -> Bool {
        guard !stopped, let node = element, let current = focused(pid), CFEqual(node,current), !secure(current),
              let range = selection(current), range.location == location, range.length == length else { return false }
        if text.isEmpty { return true }
        guard let value = attribute(current,"AXValue") as? String else { return false }
        let ns = value as NSString
        return anchor + text.utf16.count <= ns.length &&
            ns.substring(with:NSRange(location:anchor,length:text.utf16.count)) == text
    }
    func submitVerified(_ text: String) -> Bool {
        guard mode == .terminal, !text.isEmpty, !busy, !unverified, written == text,
              stillFocused, !hasSelection,
              let down = CGEvent(keyboardEventSource:nil, virtualKey:36, keyDown:true),
              let up = CGEvent(keyboardEventSource:nil, virtualKey:36, keyDown:false) else { return false }
        down.flags = []
        up.flags = []
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }

    func update(_ goal:String, final:Bool, completion:@escaping ()->Void) {
        if busy {
            pending = { self.update(goal,final:final,completion:completion) }
            return
        }
        bind()
        guard !stopped, let node = element else { completion(); return }
        if !mode.accepts(final:final,selected:hasSelection) { completion(); return }
        // Keep the existing text visible during corrections. Animate only growth.
        let remaining = goal.count - written.count
        let limit = final ? 5 : 9
        let step = max(1,(remaining + limit - 1) / limit)
        let text = mode == .terminal || initialLength > 0 ? goal : String(goal.prefix(written.count + step))
        guard text != written else { completion(); return }
        guard matches(anchor + written.utf16.count,initialLength,written) else {
            stopped = true
            completion()
            return
        }
        busy = true
        var prefix = ""
        for (a,b) in zip(written,text) {
            if a != b { break }
            prefix.append(a)
        }
        let offset = anchor + prefix.utf16.count
        let count = written.utf16.count - prefix.utf16.count
        let suffix = String(text.dropFirst(prefix.count))
        func finish(_ success:Bool) {
            if success { self.unverified = false; self.written = text; self.initialLength = 0 }
            else { self.stopped = true }
            self.busy = false
            if let next = self.pending {
                self.pending = nil
                next()
            } else if success && text != goal {
                self.update(goal,final:final,completion:completion)
            } else {
                completion()
            }
        }
        func verify(_ tries:Int) {
            DispatchQueue.main.asyncAfter(deadline:.now() + (final ? 0.016 : 0.021)) {
                guard !self.stopped else { finish(false); return }
                if self.matches(self.anchor + text.utf16.count,0,text) { finish(true) }
                else if tries > 0 { verify(tries-1) }
                else { finish(false) }
            }
        }
        func send(_ tries:Int) {
            guard !self.stopped else { finish(false); return }
            guard self.matches(offset,max(count,self.initialLength),self.written) else {
                if tries > 0 {
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.025) { send(tries-1) }
                } else { finish(false) }
                return
            }
            // Send short UTF-16 chunks, without splitting a grapheme.
            var chunks = [String]()
            var chunk = ""
            for ch in suffix {
                if chunk.utf16.count + ch.utf16.count > 16 && !chunk.isEmpty {
                    chunks.append(chunk)
                    chunk = ""
                }
                chunk.append(ch)
            }
            chunks.append(chunk)
            for part in chunks {
                if self.mode == .terminal {
                    guard let current = focused(self.pid), CFEqual(current,node), !secure(current) else {
                        finish(false); return
                    }
                }
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == self.pid,
                      !IsSecureEventInputEnabled() else { finish(false);return }
                for down in [true,false] {
                    guard let event = CGEvent(keyboardEventSource:nil,virtualKey:part.isEmpty ? 51 : 0,keyDown:down) else { finish(false);return }
                    event.flags = []
                    if !part.isEmpty {
                        let u = Array(part.utf16)
                        event.keyboardSetUnicodeString(stringLength:u.count,unicodeString:u)
                    }
                    self.unverified = true
                    event.postToPid(self.pid)
                }
            }
            verify(6)
        }
        if count > 0 {
            var range = CFRange(location:offset,length:count)
            guard let axRange = AXValueCreate(.cfRange,&range),
                  AXUIElementSetAttributeValue(node,"AXSelectedTextRange" as CFString,axRange) == .success else {
                finish(false);return
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.025) { send(5) }
        } else { send(0) }
    }
}

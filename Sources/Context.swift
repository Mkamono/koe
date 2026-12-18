import Cocoa

enum Context {
    static let pattern = try! NSRegularExpression(pattern: "(?<![A-Za-z0-9_@])[A-Za-z]{3,32}(?![A-Za-z0-9_@])")
    static func words(_ text: String) -> [String] {
        let input = String(text.prefix(4096)) as NSString
        return pattern.matches(in:input as String,range:NSRange(location:0,length:input.length)).map { input.substring(with:$0.range) }
    }

    // Keep title-cased phrases from a single static label alongside individual words.
    private static let phrase = try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9_@])[A-Z][a-zA-Z]+(?: [A-Z][a-zA-Z]+)+(?![A-Za-z0-9_@])"#)
    static func screenTerms(_ text: String) -> [String] {
        let input = String(text.prefix(4096)) as NSString
        let names = phrase.matches(in:input as String, range:NSRange(location:0,length:input.length))
            .filter { $0.range.length <= 32 }.map { input.substring(with:$0.range) }
        return names + words(text)
    }

    static func terminalRange(_ visible: CFRange) -> CFRange? {
        guard visible.location >= 0, visible.length > 0,
              visible.location <= Int.max - visible.length else { return nil }
        let length = min(visible.length, 4096)
        return CFRange(location:visible.location + visible.length - length, length:length)
    }

    static func terminalWords(_ text: String) -> [String] {
        var seen = Set<String>()
        var result = [String]()
        // Prefer the latest output and preserve spelling from its last occurrence.
        for word in words(text).reversed() where seen.insert(word.lowercased()).inserted {
            result.append(word)
            if result.count == 80 { break }
        }
        return result
    }

    // Only the Terminal pane focused at recording start. Never fall back to AXValue.
    static func terminal(_ pid: pid_t, pane: AXUIElement?) -> [String] {
        guard let pane, InputMode(bundleID:NSRunningApplication(processIdentifier:pid)?.bundleIdentifier) == .terminal,
              let current = focused(pid), CFEqual(current,pane), !secure(current) else { return [] }
        AXUIElementSetMessagingTimeout(current,0.08)
        var role: CFTypeRef?
        var visible: CFTypeRef?
        var range = CFRange()
        guard AXUIElementCopyAttributeValue(current,"AXRole" as CFString,&role) == .success,
              role as? String == "AXTextArea",
              AXUIElementCopyAttributeValue(current,"AXVisibleCharacterRange" as CFString,&visible) == .success,
              let visible, CFGetTypeID(visible) == AXValueGetTypeID(),
              AXValueGetValue(visible as! AXValue,.cfRange,&range),
              var bounded = terminalRange(range),
              let query = AXValueCreate(.cfRange,&bounded) else { return [] }
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(current,"AXStringForRange" as CFString,query,&value) == .success,
              let text = value as? String, text.utf16.count <= bounded.length,
              let still = focused(pid), CFEqual(still,pane), !secure(still) else { return [] }
        return terminalWords(text)
    }

    // Read static labels in one window only. Never walk editable or secure controls.
    static func scan(_ pid:pid_t) -> ScreenVocabulary {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.08)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.65
        func attr(_ node:AXUIElement, _ name:String) -> CFTypeRef? {
            var value:CFTypeRef?
            AXUIElementCopyAttributeValue(node,name as CFString,&value)
            return value
        }
        var vocabulary = ScreenVocabulary()
        func frame(_ node: AXUIElement) -> CGRect? {
            var rect = CGRect.zero
            if let value = attr(node,"AXFrame"), CFGetTypeID(value) == AXValueGetTypeID(),
               AXValueGetValue(value as! AXValue,.cgRect,&rect) { return rect }
            var origin = CGPoint.zero
            var size = CGSize.zero
            guard let pos = attr(node,"AXPosition"), let dim = attr(node,"AXSize"),
                  CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(dim) == AXValueGetTypeID(),
                  AXValueGetValue(pos as! AXValue,.cgPoint,&origin),
                  AXValueGetValue(dim as! AXValue,.cgSize,&size) else { return nil }
            return CGRect(origin:origin,size:size)
        }
        guard let window = attr(app,"AXFocusedWindow"),
              let bounds = frame(window as! AXUIElement) else { return vocabulary }
        var remaining = 900
        func visit(_ node:AXUIElement,_ depth:Int,_ viewport:CGRect) {
            if depth > 48 || remaining <= 0 || ProcessInfo.processInfo.systemUptime > deadline { return }
            remaining -= 1
            guard let role = attr(node,"AXRole") as? String,
                  !["AXTextArea","AXTextField","AXComboBox","AXSearchField"].contains(role) else {return}
            if role == "AXGroup", let sub = attr(node,"AXSubrole") as? String,
               ["AXLandmarkNavigation","AXLandmarkComplementary","AXLandmarkBanner"].contains(sub) { return }
            var clip = viewport
            if role == "AXScrollArea" || role == "AXWebArea" {
                if let region = frame(node) { clip = viewport.intersection(region) }
                if clip.isEmpty { return }
            }
            if role == "AXStaticText" || role == "AXLink" {
                // Chromium clips offscreen labels into one-pixel strips at the edge.
                guard let rect = frame(node), clip.intersection(rect).height >= 6,
                      clip.intersection(rect).width >= 6,
                      attr(node,"AXHidden") as? Bool != true else { return }
                for attribute in ["AXValue","AXTitle"] {
                    guard let text = attr(node,attribute) as? String else {continue}
                    vocabulary.add(text,english:screenTerms(text))
                    if !text.isEmpty { break }
                }
                return
            }
            let children = attr(node,"AXChildren") as? [AXUIElement] ?? []
            for child in children.reversed() {
                if remaining <= 0 || ProcessInfo.processInfo.systemUptime > deadline {break}
                visit(child,depth+1,clip)
            }
        }
        visit(window as! AXUIElement,0,bounds)
        guard let current = attr(app,"AXFocusedWindow"), CFEqual(current,window) else { return ScreenVocabulary() }
        return vocabulary
    }
}

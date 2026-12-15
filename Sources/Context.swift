import Cocoa

enum Context {
    static let pattern = try! NSRegularExpression(pattern: "(?<![A-Za-z0-9_@])[A-Za-z]{4,32}(?![A-Za-z0-9_@])")
    static func words(_ text: String) -> [String] {
        let input = String(text.prefix(4096)) as NSString
        return pattern.matches(in:input as String,range:NSRange(location:0,length:input.length)).map { input.substring(with:$0.range) }
    }

    // Read static labels in one window only. Never walk editable or secure controls.
    static func scan(_ pid:pid_t) -> [String] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.08)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.65
        func attr(_ node:AXUIElement, _ name:String) -> CFTypeRef? {
            var value:CFTypeRef?
            AXUIElementCopyAttributeValue(node,name as CFString,&value)
            return value
        }
        guard let window = attr(app,"AXFocusedWindow") else {return []}
        var hits = [String]()
        var seen = Set<String>()
        var remaining = 900
        func visit(_ node:AXUIElement,_ depth:Int) {
            if depth > 48 || remaining <= 0 || hits.count >= 80 || ProcessInfo.processInfo.systemUptime > deadline { return }
            remaining -= 1
            guard let role = attr(node,"AXRole") as? String,
                  !["AXTextArea","AXTextField","AXComboBox","AXSearchField"].contains(role) else {return}
            if role == "AXStaticText" || role == "AXLink" {
                for attribute in ["AXValue","AXTitle"] {
                    guard let text = attr(node,attribute) as? String else {continue}
                    for word in words(text) where seen.insert(word.lowercased()).inserted {
                        hits.append(word)
                        if hits.count >= 80 {return}
                    }
                }
                return
            }
            let children = attr(node,"AXChildren") as? [AXUIElement] ?? []
            for child in children.reversed() {
                if hits.count >= 80 || remaining <= 0 || ProcessInfo.processInfo.systemUptime > deadline {break}
                visit(child,depth+1)
            }
        }
        visit(window as! AXUIElement,0)
        return hits
    }
}

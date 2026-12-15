import Cocoa

enum MenuIcon: CaseIterable {
    case idle, recording, error

    var image: NSImage {
        let color: NSColor
        switch self {
        case .idle: color = .black
        case .recording: color = .systemBlue
        case .error: color = .systemOrange
        }
        // The five rounded bars follow the app icon, aligned to the Retina pixel grid.
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            color.setFill()
            for (index, height) in [5, 10, 16, 10, 5].enumerated() {
                let bar = NSRect(x: 1 + CGFloat(index) * 3.5, y: 9 - CGFloat(height) / 2,
                                 width: 2, height: CGFloat(height))
                NSBezierPath(roundedRect: bar, xRadius: 1, yRadius: 1).fill()
            }
            return true
        }
        icon.isTemplate = self == .idle
        icon.accessibilityDescription = "Koe"
        return icon
    }
}

import Foundation

// Fractions of the travel available to the panel, independent of Dock size and scale.
struct DraftPosition: Codable {
    let display: String
    let x: CGFloat
    let y: CGFloat

    init(display: String, frame: CGRect, visible: CGRect) {
        self.display = display
        x = (frame.minX - visible.minX) / max(1, visible.width - frame.width)
        y = (frame.minY - visible.minY) / max(1, visible.height - frame.height)
    }

    func origin(size: CGSize, visible: CGRect) -> CGPoint {
        CGPoint(x: visible.minX + min(1, max(0, x)) * max(0, visible.width - size.width),
                y: visible.minY + min(1, max(0, y)) * max(0, visible.height - size.height))
    }
}

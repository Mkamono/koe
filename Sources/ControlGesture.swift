import Foundation

// Events use the system uptime clock. No timer is needed while idle.
struct ControlGesture {
    enum Input { case down, up, other, arm }
    enum Action { case none, schedule, start, stop }
    private enum Phase {
        case idle, first(TimeInterval), waiting(TimeInterval)
        case second(TimeInterval), started(TimeInterval), stopping
    }

    static let holdDuration = 0.30
    private var phase = Phase.idle

    // System shortcuts can consume keyDown before the AppKit monitor sees it.
    private var initialKeyCount: UInt32 = 0

    mutating func handle(_ input: Input, at time: TimeInterval, recording: Bool,
                         keyCount: UInt32) -> Action {
        switch phase {
        case .first, .waiting, .second:
            if keyCount != initialKeyCount { phase = .idle }
        default: break
        }
        switch (phase, input) {
        // Wait for release so a Control chord can cancel the stop.
        case (.idle, .down) where recording, (.waiting, .down) where recording:
            phase = .stopping
        case (.stopping, .up):
            phase = .idle
            return recording ? .stop : .none
        case (.waiting(let up), .down) where time >= up && time - up <= 0.35:
            phase = .second(time)
            return .schedule
        case (.idle, .down), (.waiting, .down):
            initialKeyCount = keyCount
            phase = .first(time)
        case (.first(let down), .up) where time >= down && time - down <= 0.30:
            phase = .waiting(time)
        case (.second(let down), .arm):
            phase = .started(down)
            return .start
        case (.second, .up):
            phase = .idle
            return .start
        case (.started(let down), .up):
            phase = .idle
            return time - down >= Self.holdDuration ? .stop : .none
        case (.started, _), (_, .arm):
            break
        default:
            phase = .idle
        }
        return .none
    }
}

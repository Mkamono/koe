import Foundation

// Events use the system uptime clock. No timer is needed while idle.
struct ControlGesture {
    enum Input { case down, up, other, arm }
    enum Action { case none, schedule, start, stop }
    private enum Phase {
        case idle, first(TimeInterval), waiting(TimeInterval)
        case second(TimeInterval, alreadyRecording: Bool), started(TimeInterval)
    }

    static let chordDelay = 0.075
    static let holdDuration = 0.30
    private var phase = Phase.idle

    mutating func handle(_ input: Input, at time: TimeInterval, recording: Bool) -> Action {
        switch (phase, input) {
        case (.waiting(let up), .down) where time >= up && time - up <= 0.35:
            phase = .second(time, alreadyRecording: recording)
            return recording ? .none : .schedule
        case (.idle, .down), (.waiting, .down):
            phase = .first(time)
        case (.first(let down), .up) where time >= down && time - down <= 0.30:
            phase = .waiting(time)
        case (.second(let down, false), .arm):
            phase = .started(down)
            return .start
        case (.second(_, let active), .up):
            phase = .idle
            return active ? .stop : .start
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

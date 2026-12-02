import Foundation

public enum EffectCompletion: Sendable {
    case visible, opened, paused, autoCleared, interrupted, tick
    case sample(Double)
}

/// One optional click after a visible desktop effect opens and settles near its working angle.
public struct OpeningSoundState {
    private var wasVisible = false
    private var awaitingSettlement = false
    private var anchor: Double?
    private var settledSince: TimeInterval?
    public init() {}
    public var deadline: TimeInterval? { awaitingSettlement ? settledSince.map { $0 + 0.15 } : nil }
    public mutating func handle(_ event: EffectCompletion, now: TimeInterval, workingAngle: Double) -> Bool {
        guard now.isFinite, workingAngle.isFinite else { return false }
        switch event {
        case .visible:
            self = OpeningSoundState()
            wasVisible = true
        case .opened:
            awaitingSettlement = wasVisible
        case .paused, .autoCleared, .interrupted:
            self = OpeningSoundState()
        case .sample(let angle):
            guard awaitingSettlement else { return false }
            guard angle.isFinite, abs(angle - workingAngle) <= 1 else {
                anchor = nil
                settledSince = nil
                return false
            }
            if anchor == nil || abs(angle - (anchor ?? angle)) > 1 {
                anchor = angle
                settledSince = now
            }
        case .tick:
            guard awaitingSettlement, let settledSince, now - settledSince >= 0.15 - 1e-9 else {
                return false
            }
            self = OpeningSoundState()
            return true
        }
        return false
    }
}

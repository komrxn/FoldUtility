import Foundation

public enum MotionDirection: Sendable { case closing, opening, stationary }

public struct MotionState: Sendable {
    public var direction: MotionDirection = .stationary
    public var closingDegrees250ms: Double = 0
    public var range700ms: Double = 0
    public var lastSuccessfulRead: TimeInterval?
    public var lastMovementTime: TimeInterval?
    public var latestAngle: Double?
}

public struct MotionEstimator {
    private var samples: [LidSample] = []
    private var anchorAngle: Double?
    private var lastChange: TimeInterval?
    public private(set) var state = MotionState()
    public init() {}

    public mutating func ingest(_ sample: LidSample) -> MotionState {
        guard sample.degrees.isFinite, (0...180).contains(sample.degrees), sample.timestamp.isFinite,
            state.lastSuccessfulRead.map({ sample.timestamp >= $0 }) ?? true
        else { return state }
        if let previous = state.latestAngle, sample.degrees != previous {
            state.direction = sample.degrees < previous ? .closing : .opening
            lastChange = sample.timestamp
        }
        if lastChange.map({ sample.timestamp - $0 > 0.25 }) ?? true { state.direction = .stationary }
        if anchorAngle == nil || abs(sample.degrees - (anchorAngle ?? sample.degrees)) > 1 {
            anchorAngle = sample.degrees
            state.lastMovementTime = sample.timestamp
        }
        samples.append(sample)
        samples.removeAll { $0.timestamp < sample.timestamp - 0.7 - 1e-9 }
        if samples.count > 64 { samples.removeFirst(samples.count - 64) }
        let recent = samples.filter { $0.timestamp >= sample.timestamp - 0.25 - 1e-9 }
        state.closingDegrees250ms = max(0, (recent.first?.degrees ?? sample.degrees) - sample.degrees)
        let angles = samples.map(\.degrees)
        state.range700ms = (angles.max() ?? sample.degrees) - (angles.min() ?? sample.degrees)
        state.lastSuccessfulRead = sample.timestamp
        state.latestAngle = sample.degrees
        return state
    }
}

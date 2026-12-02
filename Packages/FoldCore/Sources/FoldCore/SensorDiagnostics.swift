import Foundation

public struct SensorDiagnosticSummary: Codable {
    public let modelIdentifier: String
    public let osVersion: String
    public let status: SensorStatus
    public let sampleCount: Int
    public let distinctAngleCount: Int
    public let readRateHz: Double
    public let lastAngle: Double?
}

/// Diagnostics include angles/timings only, never screen content or serial numbers.
public struct SensorDiagnostics {
    private var status: SensorStatus = .missing
    private var sampleCount = 0
    private var distinctAngleCount = 0
    private var firstTimestamp: TimeInterval?
    private var lastTimestamp: TimeInterval?
    private var lastAngle: Double?
    public init() {}

    public mutating func record(_ event: SensorEvent) {
        switch event {
        case .status(let status): self.status = status
        case .sample(let sample):
            guard sample.degrees.isFinite, (0...180).contains(sample.degrees), sample.timestamp.isFinite,
                lastTimestamp.map({ sample.timestamp >= $0 }) ?? true
            else { return }
            firstTimestamp = firstTimestamp ?? sample.timestamp
            lastTimestamp = sample.timestamp
            sampleCount += 1
            if sample.degrees != lastAngle { distinctAngleCount += 1 }
            lastAngle = sample.degrees
        }
    }

    public func summary(modelIdentifier: String, osVersion: String) -> SensorDiagnosticSummary {
        let elapsed = (lastTimestamp ?? 0) - (firstTimestamp ?? 0)
        let rate = elapsed > 0 ? Double(max(sampleCount - 1, 0)) / elapsed : 0
        return SensorDiagnosticSummary(
            modelIdentifier: modelIdentifier, osVersion: osVersion, status: status,
            sampleCount: sampleCount, distinctAngleCount: distinctAngleCount, readRateHz: rate,
            lastAngle: lastAngle
        )
    }
}

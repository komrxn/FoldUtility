import Foundation

public struct LidSample: Equatable, Sendable {
    public let degrees: Double
    public let timestamp: TimeInterval
    public init(degrees: Double, timestamp: TimeInterval) {
        self.degrees = degrees
        self.timestamp = timestamp
    }
}

public enum SensorStatus: Equatable, Codable, Sendable {
    case missing
    case denied(code: Int32)
    case readError(code: Int32?, detail: String)
    case connected
}

public enum SensorEvent: Equatable, Sendable {
    case sample(LidSample)
    case status(SensorStatus)
}

public enum SensorFailure: Error, LocalizedError, Equatable {
    case missing
    case denied(code: Int32)
    case readError(code: Int32?, detail: String)

    public var status: SensorStatus {
        switch self {
        case .missing: return .missing
        case .denied(let code): return .denied(code: code)
        case .readError(let code, let detail): return .readError(code: code, detail: detail)
        }
    }

    public var errorDescription: String? {
        switch self {
        case .missing: return "No matching lid-angle device was found."
        case .denied(let code): return "Lid-angle device access was denied (\(code))."
        case .readError(let code, let detail): return "Lid-angle read failed: \(detail) (\(code ?? 0))."
        }
    }
}

public protocol LidAngleSource: AnyObject {
    func start(onEvent: @escaping @MainActor (SensorEvent) -> Void)
    func setPollingHz(_ hz: Int)
    func stop()
}

public enum LidReport {
    public static func decode(_ bytes: [UInt8]) -> Double? {
        guard bytes.count >= 3, bytes[0] == 1 else { return nil }
        let value = Int(bytes[1]) | Int(bytes[2]) << 8
        guard value <= 180 else { return nil }
        return Double(value)
    }
}

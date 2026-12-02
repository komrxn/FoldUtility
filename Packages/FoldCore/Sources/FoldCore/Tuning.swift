import Foundation

public enum EffectStyle: String, Codable, CaseIterable, Sendable {
    case silk, shade, frost
}

public struct Tuning: Codable, Equatable, Sendable {
    public var perspective: Double = 0.5
    public var stretch: Double = 0
    public var blur: Double = 0.05
    public var blurStarts: Double = 0.25
    public var blurSpread: Double = 0.35
    public var shadow: Double = 0.35
    public var workingAngle: Double = 95

    public init() {}

    public static func defaults(for style: EffectStyle) -> Tuning {
        // Styles alter shading; the controls retain the same calibrated geometry.
        Tuning()
    }

    public func sanitized() -> Tuning {
        var safe = self
        let fallback = Tuning()
        safe.perspective = Self.bounded(perspective, fallback: fallback.perspective, range: 0...1)
        safe.stretch = Self.bounded(stretch, fallback: fallback.stretch, range: 0...1)
        safe.blur = Self.bounded(blur, fallback: fallback.blur, range: 0...1)
        safe.blurStarts = Self.bounded(blurStarts, fallback: fallback.blurStarts, range: 0...1)
        safe.blurSpread = Self.bounded(blurSpread, fallback: fallback.blurSpread, range: 0...1)
        safe.shadow = Self.bounded(shadow, fallback: fallback.shadow, range: 0...1)
        safe.workingAngle = Self.bounded(workingAngle, fallback: fallback.workingAngle, range: 40...120)
        return safe
    }

    private static func bounded(_ value: Double, fallback: Double, range: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

import Foundation

/// Homogeneous UV transform for a fixed virtual screen. The ray-intersection
/// coefficient in denominator.w preserves the original positive-distance guard.
public struct FoldProjection: Sendable {
    public let x: SIMD4<Double>
    public let y: SIMD4<Double>
    public let denominator: SIMD4<Double>

    public func sourceUV(destinationUV uv: SIMD2<Double>) -> SIMD2<Double>? {
        guard uv.x.isFinite, uv.y.isFinite, (0...1).contains(uv.x), (0...1).contains(uv.y) else { return nil }
        let d = denominator.x * uv.x + denominator.y * uv.y + denominator.z
        guard abs(d) > 1e-8, denominator.w / d > 0 else { return nil }
        let result = SIMD2((x.x * uv.x + x.y * uv.y + x.z) / d, (y.x * uv.x + y.y * uv.y + y.z) / d)
        let epsilon = 1e-12
        guard result.x.isFinite, result.y.isFinite, (-epsilon...1 + epsilon).contains(result.x),
            (-epsilon...1 + epsilon).contains(result.y)
        else { return nil }
        return SIMD2(min(1, max(0, result.x)), min(1, max(0, result.y)))
    }
}

extension FoldGeometry {
    /// Equivalent to sourceUV's independent ray construction, with all angles
    /// and viewer geometry evaluated once per frame rather than per pixel.
    public static func projection(angleDegrees: Double, tuning: Tuning, displayMeters size: SIMD2<Double>)
        -> FoldProjection?
    {
        guard angleDegrees.isFinite, (0...180).contains(angleDegrees), size.x.isFinite, size.y.isFinite,
            size.x > 0, size.y > 0
        else { return nil }
        let t = tuning.sanitized()
        let theta = angleDegrees * .pi / 180
        let start = t.workingAngle * .pi / 180
        let entry = entryWeight(angleDegrees: angleDegrees, workingAngle: t.workingAngle)
        let reference = min(
            max(theta, 175 * .pi / 180), theta + (start - theta) * entry * (1 + 0.35 * t.stretch))
        let eyeY = 0.85 - 0.72 * t.perspective + size.y * 0.5 * cos(start)
        let eyeZ = size.y * 0.5 * sin(start)
        let sinRef = sin(reference)
        let cosRef = cos(reference)
        let k = sinRef * eyeY - cosRef * eyeZ
        let rayY = size.y * cos(theta)
        let rayZ = size.y * sin(theta)
        let d0 = -sinRef * rayY + cosRef * rayZ + k
        let dv = sinRef * rayY - cosRef * rayZ
        let eyeOnPlane = (eyeY * cosRef + eyeZ * sinRef) / size.y
        let beta = 1 - eyeOnPlane
        let along = cos(theta - reference)
        return FoldProjection(
            x: SIMD4(k, 0.5 * dv, 0.5 * (d0 - k), 0),
            y: SIMD4(0, beta * dv + k * along, beta * d0 - k * (along - eyeOnPlane), 0),
            denominator: SIMD4(0, dv, d0, k))
    }
}

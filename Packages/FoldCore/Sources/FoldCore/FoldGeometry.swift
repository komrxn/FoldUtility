import Foundation

/// Inverse ray projection in metres. UV's y=1 is the physical hinge.
public enum FoldGeometry {
    public static func sourceUV(
        destinationUV uv: SIMD2<Double>, angleDegrees: Double, tuning: Tuning,
        displayMeters size: SIMD2<Double>
    ) -> SIMD2<Double>? {
        guard uv.x.isFinite, uv.y.isFinite, (0...1).contains(uv.x), (0...1).contains(uv.y),
            angleDegrees.isFinite, (0...180).contains(angleDegrees), size.x.isFinite, size.y.isFinite,
            size.x > 0, size.y > 0
        else { return nil }
        let tuning = tuning.sanitized()
        let theta = angleDegrees * .pi / 180
        let start = tuning.workingAngle * .pi / 180
        let entry = entryWeight(angleDegrees: angleDegrees, workingAngle: tuning.workingAngle)
        // Full compensation is the baseline. Optional depth turns the virtual
        // sheet farther away; it never mixes screen-space UVs independently.
        let reference = min(
            max(theta, 175 * .pi / 180),
            theta + (start - theta) * entry * (1 + 0.35 * tuning.stretch))
        // Viewer stays fixed at the centre height of the starting screen.
        // Perspective adjusts viewing distance, never compensation strength.
        let eye = SIMD3<Double>(
            0, 0.85 - 0.72 * tuning.perspective + size.y * 0.5 * cos(start),
            size.y * 0.5 * sin(start))
        let point = SIMD3<Double>(
            (uv.x - 0.5) * size.x, (1 - uv.y) * size.y * cos(theta), (1 - uv.y) * size.y * sin(theta))
        let ray = point - eye
        let normal = SIMD3<Double>(0, -sin(reference), cos(reference))
        let denominator = dot(normal, ray)
        guard abs(denominator) > 1e-8 else { return nil }
        let distance = -dot(normal, eye) / denominator
        guard distance.isFinite, distance > 0 else { return nil }
        let intersection = eye + distance * ray
        let projected = SIMD2<Double>(
            intersection.x / size.x + 0.5,
            1 - (intersection.y * cos(reference) + intersection.z * sin(reference)) / size.y)
        let result = projected
        let epsilon = 1e-12
        guard result.x.isFinite, result.y.isFinite, (-epsilon...1 + epsilon).contains(result.x),
            (-epsilon...1 + epsilon).contains(result.y)
        else { return nil }
        return SIMD2(min(1, max(0, result.x)), min(1, max(0, result.y)))
    }
    public static func entryWeight(angleDegrees: Double, workingAngle: Double) -> Double {
        guard angleDegrees.isFinite, workingAngle.isFinite else { return 0 }
        return smoothstep((workingAngle - angleDegrees) / 3)
    }
    public static func blackFade(angleDegrees: Double) -> Double {
        guard angleDegrees.isFinite else { return 1 }
        return smoothstep((27 - angleDegrees) / 10)
    }
    private static func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        a.x * b.x + a.y * b.y + a.z * b.z
    }
    private static func smoothstep(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }
}

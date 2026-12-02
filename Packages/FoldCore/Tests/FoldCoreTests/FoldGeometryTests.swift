import XCTest
import simd

@testable import FoldCore

final class FoldGeometryTests: XCTestCase {
    private let size = SIMD2<Double>(0.302, 0.189)
    // Forward-project a fixed world landmark onto the moving glass, then ask
    // the inverse renderer which source pixel is there. UV lerping fails this.
    func testPrecomputedProjectionPreservesIndependentRayGeometry() throws {
        for perspective in [0.0, 0.5, 1.0] {
            for stretch in [0.0, 0.25, 1.0] {
                var tuning = Tuning()
                tuning.perspective = perspective
                tuning.stretch = stretch
                for angle in [0.0, 17, 27, 60, 81, 94, 95, 100, 120, 180] {
                    let size = SIMD2<Double>(0.302, 0.189)
                    let projection = try XCTUnwrap(
                        FoldGeometry.projection(
                            angleDegrees: angle, tuning: tuning, displayMeters: size))
                    for y in 0...10 {
                        for x in 0...10 {
                            let uv = SIMD2<Double>(Double(x) / 10, Double(y) / 10)
                            let reference = FoldGeometry.sourceUV(
                                destinationUV: uv,
                                angleDegrees: angle, tuning: tuning, displayMeters: size)
                            let projected = projection.sourceUV(destinationUV: uv)
                            if let reference, let projected {
                                XCTAssertEqual(projected.x, reference.x, accuracy: 1e-10)
                                XCTAssertEqual(projected.y, reference.y, accuracy: 1e-10)
                            } else {
                                XCTAssertEqual(projected == nil, reference == nil)
                            }
                        }
                    }
                }
            }
        }
    }

    func testWorldLandmarkStaysOnTheSameViewingRayAtEveryDistance() throws {
        for perspective in [0.0, 0.5, 1.0] {
            var tuning = Tuning()
            tuning.perspective = perspective
            tuning.stretch = 0
            let reference = tuning.workingAngle * .pi / 180
            let eye = SIMD3<Double>(
                0, 0.85 - 0.72 * perspective + size.y * 0.5 * cos(reference),
                size.y * 0.5 * sin(reference))
            let source = SIMD2<Double>(0.3, 0.75)
            let landmark = SIMD3<Double>(
                (source.x - 0.5) * size.x,
                (1 - source.y) * size.y * cos(reference),
                (1 - source.y) * size.y * sin(reference))
            for angle in [92.0, 81, 60, 40] {
                let theta = angle * .pi / 180
                let up = SIMD3<Double>(0, cos(theta), sin(theta))
                let ray = landmark - eye
                // Independent forward linear solve: the viewer-to-landmark
                // ray intersects the physical glass at (x, h).
                let system = simd_double3x3(columns: (SIMD3<Double>(1, 0, 0), up, -ray))
                let physical = simd_inverse(system) * eye
                let destination = SIMD2<Double>(
                    physical.x / size.x + 0.5,
                    1 - physical.y / size.y)
                XCTAssertTrue((0...1).contains(destination.x) && (0...1).contains(destination.y))
                let actual = try XCTUnwrap(
                    FoldGeometry.sourceUV(
                        destinationUV: destination,
                        angleDegrees: angle, tuning: tuning, displayMeters: size))
                XCTAssertEqual(actual.x, source.x, accuracy: 1e-10)
                XCTAssertEqual(actual.y, source.y, accuracy: 1e-10)
            }
        }
    }

    func testWorkingAngleIsIdentity() throws {
        var tuning = Tuning()
        tuning.perspective = 1
        tuning.stretch = 1
        for y in 0...10 {
            for x in 0...10 {
                let uv = SIMD2<Double>(Double(x) / 10, Double(y) / 10)
                let result = try XCTUnwrap(
                    FoldGeometry.sourceUV(
                        destinationUV: uv, angleDegrees: tuning.workingAngle, tuning: tuning,
                        displayMeters: size))
                XCTAssertEqual(result.x, uv.x, accuracy: 1e-12)
                XCTAssertEqual(result.y, uv.y, accuracy: 1e-12)
            }
        }
    }
    func testIndependentRayIntersection() throws {
        var tuning = Tuning()
        tuning.perspective = 1
        tuning.stretch = 0
        let reference = tuning.workingAngle * .pi / 180
        let eye = SIMD3<Double>(0, 0.13 + size.y * 0.5 * cos(reference), size.y * 0.5 * sin(reference))
        let up = SIMD3<Double>(0, cos(reference), sin(reference))
        for angle in [27.0, 60, 81, 92] {
            for uv in [SIMD2<Double>(0.5, 0.5), SIMD2<Double>(0.3, 0.8), SIMD2<Double>(0.7, 0.7)] {
                let a = angle * .pi / 180
                let point = SIMD3<Double>(
                    (uv.x - 0.5) * size.x, (1 - uv.y) * size.y * cos(a), (1 - uv.y) * size.y * sin(a))
                // Independent linear-system solve: eye + t*(point-eye) = x*right + y*up.
                let system = simd_double3x3(columns: (SIMD3<Double>(1, 0, 0), up, eye - point))
                let solution = simd_inverse(system) * eye
                let expected = SIMD2<Double>(solution.x / size.x + 0.5, 1 - solution.y / size.y)
                let actual = FoldGeometry.sourceUV(
                    destinationUV: uv, angleDegrees: angle, tuning: tuning, displayMeters: size)
                if (0...1).contains(expected.x), (0...1).contains(expected.y), solution.z > 0 {
                    let valid = try XCTUnwrap(actual)
                    XCTAssertEqual(valid.x, expected.x, accuracy: 1e-10)
                    XCTAssertEqual(valid.y, expected.y, accuracy: 1e-10)
                } else {
                    XCTAssertNil(actual)
                }

            }
        }
    }
    func testHingeRowIsAnchored() throws {
        var tuning = Tuning()
        tuning.perspective = 1
        tuning.stretch = 1
        for angle in [0.0, 17, 27, 60, 81, 95, 105, 120] {
            let uv = SIMD2<Double>(0.25, 1)
            let actual = try XCTUnwrap(
                FoldGeometry.sourceUV(
                    destinationUV: uv, angleDegrees: angle, tuning: tuning, displayMeters: size))
            XCTAssertEqual(actual.x, uv.x, accuracy: 1e-12)
            XCTAssertEqual(actual.y, uv.y, accuracy: 1e-12)
        }
    }
    func testInvalidAndParallelRaysReturnNil() {
        let uv = SIMD2<Double>(0.5, 0.5)
        XCTAssertNil(
            FoldGeometry.sourceUV(
                destinationUV: uv, angleDegrees: .nan, tuning: Tuning(), displayMeters: size))
        XCTAssertNil(
            FoldGeometry.sourceUV(destinationUV: uv, angleDegrees: 181, tuning: Tuning(), displayMeters: size)
        )
        XCTAssertNil(
            FoldGeometry.sourceUV(destinationUV: uv, angleDegrees: 81, tuning: Tuning(), displayMeters: .zero)
        )
        var parallelTuning = Tuning()
        parallelTuning.perspective = 1
        let parallelHeight = 0.13
        XCTAssertNil(
            FoldGeometry.sourceUV(
                destinationUV: SIMD2(0.5, 0), angleDegrees: 0, tuning: parallelTuning,
                displayMeters: SIMD2(1, parallelHeight)))
    }
    func testBlackFade27To17Degrees() {
        XCTAssertEqual(FoldGeometry.blackFade(angleDegrees: 27), 0)
        XCTAssertEqual(FoldGeometry.blackFade(angleDegrees: 22), 0.5, accuracy: 1e-12)
        XCTAssertEqual(FoldGeometry.blackFade(angleDegrees: 17), 1)
        XCTAssertEqual(FoldGeometry.blackFade(angleDegrees: 0), 1)
        XCTAssertEqual(FoldGeometry.entryWeight(angleDegrees: 95, workingAngle: 95), 0)
        XCTAssertEqual(FoldGeometry.entryWeight(angleDegrees: 93.5, workingAngle: 95), 0.5, accuracy: 1e-12)
        XCTAssertEqual(FoldGeometry.entryWeight(angleDegrees: 92, workingAngle: 95), 1)
    }
    func testCameraControlNeverDisablesProjectionAndExtraDepthIsOptional() throws {
        let uv = SIMD2<Double>(0.3, 0.7)
        var tuning = Tuning()
        tuning.perspective = 0
        tuning.stretch = 0
        let far = try XCTUnwrap(
            FoldGeometry.sourceUV(
                destinationUV: uv, angleDegrees: 81,
                tuning: tuning, displayMeters: size))
        XCTAssertNotEqual(far.x, uv.x)
        XCTAssertNotEqual(far.y, uv.y)
        tuning.perspective = 1
        let near = try XCTUnwrap(
            FoldGeometry.sourceUV(
                destinationUV: uv, angleDegrees: 81,
                tuning: tuning, displayMeters: size))
        XCTAssertNotEqual(near.x, far.x)
        tuning.stretch = 1
        let depth = try XCTUnwrap(
            FoldGeometry.sourceUV(
                destinationUV: uv, angleDegrees: 81,
                tuning: tuning, displayMeters: size))
        XCTAssertNotEqual(depth.y, near.y)
    }
}

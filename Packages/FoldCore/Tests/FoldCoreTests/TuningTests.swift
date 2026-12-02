import Foundation
import XCTest

@testable import FoldCore

final class TuningTests: XCTestCase {
    func testUnsafeValuesAreSanitizedBeforeRendering() {
        var tuning = Tuning.defaults(for: .frost)
        tuning.perspective = -3
        tuning.stretch = 4
        tuning.blur = .infinity
        tuning.blurStarts = .nan
        tuning.blurSpread = -1
        tuning.shadow = 7
        tuning.workingAngle = .nan
        let safe = tuning.sanitized()
        XCTAssertEqual(safe.perspective, 0)
        XCTAssertEqual(safe.stretch, 1)
        XCTAssertEqual(safe.blur, 0.05)
        XCTAssertEqual(safe.blurStarts, 0.25)
        XCTAssertEqual(safe.blurSpread, 0)
        XCTAssertEqual(safe.shadow, 1)
        XCTAssertEqual(safe.workingAngle, 95)
    }

    func testWorkingAngleIsBoundedWithoutLosingValidCalibration() {
        var tuning = Tuning.defaults(for: .silk)
        for (input, expected) in [(-1.0, 40.0), (40, 40), (105.5, 105.5), (120, 120), (181, 120)] {
            tuning.workingAngle = input
            XCTAssertEqual(tuning.sanitized().workingAngle, expected)
        }
    }

    func testSavedTuningRoundTripsAllControls() throws {
        var tuning = Tuning.defaults(for: .shade)
        tuning.perspective = 0.42
        tuning.stretch = 0.31
        tuning.blur = 0.18
        tuning.blurStarts = 0.12
        tuning.blurSpread = 0.54
        tuning.shadow = 0.66
        tuning.workingAngle = 103.5
        let restored = try JSONDecoder().decode(Tuning.self, from: JSONEncoder().encode(tuning))
        XCTAssertEqual(restored, tuning)
    }

    func testFrostStartsWithReferenceTuning() {
        let tuning = Tuning.defaults(for: .frost).sanitized()
        XCTAssertEqual(tuning.perspective, 0.5)
        XCTAssertEqual(tuning.stretch, 0)
        XCTAssertEqual(tuning.blur, 0.05)
        XCTAssertEqual(tuning.blurStarts, 0.25)
        XCTAssertEqual(tuning.blurSpread, 0.35)
        XCTAssertEqual(tuning.shadow, 0.35)
        XCTAssertEqual(tuning.workingAngle, 95)
    }
}

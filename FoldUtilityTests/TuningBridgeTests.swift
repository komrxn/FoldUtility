import FoldCore
import XCTest

@testable import FoldUtility

final class TuningBridgeTests: XCTestCase {
    func testOpenDesktopRemainsUnwarpedAtWorkingAngle() {
        let tuning = Tuning.defaults(for: .frost)
        XCTAssertEqual(BendMath.progress(angle: tuning.workingAngle, clearAngle: tuning.workingAngle), 0)
        XCTAssertEqual(BendMath.progress(angle: 120, clearAngle: tuning.workingAngle), 0)
    }

    func testSmoothingHasSameResultAt60And120Hz() {
        let oneStep = BendMath.smooth(current: 0, target: 1, dt: 1 / 60.0)
        let twoSteps = BendMath.smooth(
            current: BendMath.smooth(current: 0, target: 1, dt: 1 / 120.0),
            target: 1, dt: 1 / 120.0
        )
        XCTAssertEqual(oneStep, twoSteps, accuracy: 1e-9)
    }
}

import XCTest

@testable import FoldCore

final class RenderSchedulerTests: XCTestCase {
    func testIdenticalFingerprintDoesNotDraw() {
        var scheduler = RenderScheduler()
        let fingerprint = RenderFingerprint(
            sourceSequence: 1, angleDegrees: 81, opacity: 1, tuning: Tuning(), style: .frost,
            drawableSize: SIMD2(960, 600))
        XCTAssertTrue(scheduler.needsDraw(fingerprint, visible: true))
        scheduler.didDraw(fingerprint)
        XCTAssertFalse(scheduler.needsDraw(fingerprint, visible: true))
    }
    func testOpacityFadeStillDraws() {
        var scheduler = RenderScheduler()
        var fingerprint = RenderFingerprint(
            sourceSequence: 1, angleDegrees: 81, opacity: 1, tuning: Tuning(), style: .frost,
            drawableSize: SIMD2(960, 600))
        scheduler.didDraw(fingerprint)
        fingerprint.opacity = 0.9
        XCTAssertTrue(scheduler.needsDraw(fingerprint, visible: true))
    }
    func testHiddenPreviewNeverDrawsAndDoesNotConsumeChanges() {
        var scheduler = RenderScheduler()
        let fingerprint = RenderFingerprint(
            sourceSequence: 1, angleDegrees: 81, opacity: 1, tuning: Tuning(), style: .frost,
            drawableSize: SIMD2(960, 600))
        XCTAssertFalse(scheduler.needsDraw(fingerprint, visible: false))
        XCTAssertTrue(scheduler.needsDraw(fingerprint, visible: true))
        scheduler.didDraw(fingerprint)
    }
}

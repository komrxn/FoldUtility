import XCTest

@testable import FoldCore

final class OpeningSoundTests: XCTestCase {
    func testOpenSoundOnceOnlyAtSettledWorkingAngle() {
        var state = OpeningSoundState()
        _ = state.handle(.visible, now: 0, workingAngle: 95)
        _ = state.handle(.opened, now: 1, workingAngle: 95)
        XCTAssertFalse(state.handle(.sample(95), now: 1, workingAngle: 95))
        XCTAssertFalse(state.handle(.tick, now: 1.149, workingAngle: 95))
        XCTAssertTrue(state.handle(.tick, now: 1.151, workingAngle: 95))
        XCTAssertFalse(state.handle(.tick, now: 2, workingAngle: 95))
    }
    func testNoSoundOnPauseOrAutoClear() {
        for event in [EffectCompletion.paused, .autoCleared, .interrupted] {
            var state = OpeningSoundState()
            _ = state.handle(.visible, now: 0, workingAngle: 95)
            _ = state.handle(.opened, now: 1, workingAngle: 95)
            _ = state.handle(.sample(95), now: 1, workingAngle: 95)
            _ = state.handle(event, now: 1.1, workingAngle: 95)
            XCTAssertFalse(state.handle(.tick, now: 1.2, workingAngle: 95))
        }
    }
    func testMotionRestartsSettlementAndWrongAngleDoesNotPlay() {
        var state = OpeningSoundState()
        _ = state.handle(.visible, now: 0, workingAngle: 95)
        _ = state.handle(.opened, now: 1, workingAngle: 95)
        _ = state.handle(.sample(95), now: 1, workingAngle: 95)
        _ = state.handle(.sample(100), now: 1.1, workingAngle: 95)
        XCTAssertFalse(state.handle(.tick, now: 2, workingAngle: 95))
        _ = state.handle(.sample(95), now: 2.1, workingAngle: 95)
        XCTAssertTrue(state.handle(.tick, now: 2.251, workingAngle: 95))
    }
    func testPreviewAndFailedPreparationNeverPlay() {
        var state = OpeningSoundState()
        _ = state.handle(.opened, now: 1, workingAngle: 95)
        _ = state.handle(.sample(95), now: 1, workingAngle: 95)
        XCTAssertFalse(state.handle(.tick, now: 2, workingAngle: 95))
    }
}

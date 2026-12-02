import XCTest

@testable import FoldCore

final class EnergyPolicyTests: XCTestCase {
    func testResolutionCapPreservesAspectAndNeverUpscales() {
        XCTAssertEqual(ResolutionBudget.size(width: 3024, height: 1964, maximum: 1920), SIMD2(1920, 1247))
        XCTAssertEqual(ResolutionBudget.size(width: 600, height: 800, maximum: 1920), SIMD2(600, 800))
        XCTAssertEqual(ResolutionBudget.size(width: 3024, height: 1964, maximum: 0), SIMD2(3024, 1964))
        XCTAssertEqual(ResolutionBudget.size(width: 0, height: 600, maximum: 1920), SIMD2(0, 0))
    }
    func testActiveStartsAtNativeDisplayRateWithoutWaitingForMeasurements() {
        for displayHz in [48, 60, 80, 90, 120, 144] {
            var input = EnergyInput(phase: .active)
            input.displayHz = displayHz
            let budget = EnergyPolicy.budget(for: input)
            XCTAssertEqual(budget.renderFPS, displayHz, "display \(displayHz) Hz")
            XCTAssertEqual(budget.captureFPS, displayHz, "display \(displayHz) Hz")
        }
    }

    func testCapturePreparationAndMovingPreviewUseNativeRate() {
        var input = EnergyInput(phase: .preparing)
        input.displayHz = 120
        let preparing = EnergyPolicy.budget(for: input)
        XCTAssertEqual(preparing.captureFPS, 120)
        XCTAssertEqual(preparing.renderFPS, 0)

        input.phase = .disabled
        input.studioVisible = true
        input.previewMoving = true
        input.displayHz = 90
        let preview = EnergyPolicy.budget(for: input)
        XCTAssertEqual(preview.renderFPS, 90)
        XCTAssertEqual(preview.captureFPS, 0)
    }

    func testGPUOverloadIsRelativeToNativeFrameDeadline() {
        let cases: [(displayHz: Int, gpuMilliseconds: Double, expectedFPS: Int)] = [
            (48, 15.625, 48), (48, 15.626, 24),
            (60, 12.5, 60), (60, 12.51, 30),
            (80, 9.375, 80), (80, 9.376, 40),
            (90, 8.33, 90), (90, 8.34, 45),
            (120, 4, 120), (120, 6.25, 120), (120, 6.26, 60),
        ]
        for testCase in cases {
            var input = EnergyInput(phase: .active)
            input.displayHz = testCase.displayHz
            input.gpuP95Milliseconds = testCase.gpuMilliseconds
            let budget = EnergyPolicy.budget(for: input)
            XCTAssertEqual(budget.renderFPS, testCase.expectedFPS, "\(testCase)")
            XCTAssertEqual(budget.captureFPS, testCase.expectedFPS, "\(testCase)")
            XCTAssertEqual(budget.blurResolution, 2560)
            XCTAssertEqual(budget.maximumDrawableDimension, 0)
        }
    }

    func testInvalidGPUMeasurementsDoNotLimitAnUnmeasuredDisplay() {
        for measurement in [Double.nan, .infinity, -.infinity, -1] {
            var input = EnergyInput(phase: .active)
            input.displayHz = 120
            input.gpuP95Milliseconds = measurement
            input.stableBudgetSeconds = .infinity
            let budget = EnergyPolicy.budget(for: input)
            XCTAssertEqual(budget.renderFPS, 120)
            XCTAssertEqual(budget.captureFPS, 120)
        }
    }

    func testInvalidDisplayRateFallsBackWhileSmallDisplaysAreNeverExceeded() {
        for displayHz in [0, -1] {
            var input = EnergyInput(phase: .active)
            input.displayHz = displayHz
            let budget = EnergyPolicy.budget(for: input)
            XCTAssertEqual(budget.renderFPS, 60)
            XCTAssertEqual(budget.captureFPS, 60)
        }
        var input = EnergyInput(phase: .active)
        input.displayHz = 10
        input.lowPower = true
        XCTAssertEqual(EnergyPolicy.budget(for: input).renderFPS, 10)
        XCTAssertEqual(EnergyPolicy.budget(for: input).captureFPS, 10)
        input.thermal = .serious
        XCTAssertEqual(EnergyPolicy.budget(for: input).renderFPS, 10)
        XCTAssertEqual(EnergyPolicy.budget(for: input).captureFPS, 10)
    }

    func testGovernorStartsShortGesturesAtNativeRate() {
        var governor = EnergyGovernor()
        var input = EnergyInput(phase: .active)
        input.displayHz = 120
        XCTAssertEqual(governor.budget(for: input, now: 0).renderFPS, 120)
        input.gpuP95Milliseconds = 4
        let budget = governor.budget(for: input, now: 0.12)
        XCTAssertEqual(budget.renderFPS, 120)
        XCTAssertEqual(budget.captureFPS, 120)
    }

    func testGovernorRequiresTwoSecondsOfHealthyEvidenceToRecoverFromOverload() {
        var governor = EnergyGovernor()
        var input = EnergyInput(phase: .active)
        input.displayHz = 120
        input.gpuP95Milliseconds = 6.26
        XCTAssertEqual(governor.budget(for: input, now: 0).renderFPS, 60)

        input.gpuP95Milliseconds = 5
        XCTAssertEqual(governor.budget(for: input, now: 1).renderFPS, 60)
        XCTAssertEqual(governor.budget(for: input, now: 2.99).renderFPS, 60)
        let recovered = governor.budget(for: input, now: 3)
        XCTAssertEqual(recovered.renderFPS, 120)
        XCTAssertEqual(recovered.captureFPS, 120)

        input.gpuP95Milliseconds = 6
        XCTAssertEqual(governor.budget(for: input, now: 3.1).renderFPS, 120)
        input.gpuP95Milliseconds = 6.26
        XCTAssertEqual(governor.budget(for: input, now: 4).renderFPS, 60)
    }

    func testGovernorRecoveryUsesDisplayDeadlineAndKeepsHalfNativeCapture() {
        var governor = EnergyGovernor()
        var input = EnergyInput(phase: .active)
        input.displayHz = 90
        input.gpuP95Milliseconds = 9
        let overloaded = governor.budget(for: input, now: 0)
        XCTAssertEqual(overloaded.renderFPS, 45)
        XCTAssertEqual(overloaded.captureFPS, 45)

        input.gpuP95Milliseconds = 6.6
        XCTAssertEqual(governor.budget(for: input, now: 1).renderFPS, 45)
        XCTAssertEqual(governor.budget(for: input, now: 3).renderFPS, 90)
    }

    func testGovernorRecoveryRestartsWhenEvidenceLosesItsHeadroom() {
        var governor = EnergyGovernor()
        var input = EnergyInput(phase: .active)
        input.displayHz = 120
        input.gpuP95Milliseconds = 8
        _ = governor.budget(for: input, now: 0)
        input.gpuP95Milliseconds = 4
        XCTAssertEqual(governor.budget(for: input, now: 1).renderFPS, 60)
        input.gpuP95Milliseconds = 5.01
        XCTAssertEqual(governor.budget(for: input, now: 2).renderFPS, 60)
        input.gpuP95Milliseconds = 4
        XCTAssertEqual(governor.budget(for: input, now: 3).renderFPS, 60)
        XCTAssertEqual(governor.budget(for: input, now: 4.99).renderFPS, 60)
        XCTAssertEqual(governor.budget(for: input, now: 5).renderFPS, 120)
    }

    func testGovernorMissingOrInvalidEvidenceCannotBypassOverloadRecovery() {
        let measurements: [Double?] = [nil, .nan, .infinity, -.infinity, -1]
        for measurement in measurements {
            var governor = EnergyGovernor()
            var input = EnergyInput(phase: .active)
            input.displayHz = 120
            input.gpuP95Milliseconds = 8
            _ = governor.budget(for: input, now: 0)
            input.gpuP95Milliseconds = 4
            _ = governor.budget(for: input, now: 1)
            input.gpuP95Milliseconds = measurement
            XCTAssertEqual(governor.budget(for: input, now: 2).renderFPS, 60)
            input.gpuP95Milliseconds = 4
            XCTAssertEqual(governor.budget(for: input, now: 3).renderFPS, 60)
            XCTAssertEqual(governor.budget(for: input, now: 4.99).renderFPS, 60)
            XCTAssertEqual(governor.budget(for: input, now: 5).renderFPS, 120)
        }
    }

    func testGovernorResetsMeasuredOverloadAfterInactivityOrDisplayChange() {
        var governor = EnergyGovernor()
        var input = EnergyInput(phase: .active)
        input.displayHz = 120
        input.gpuP95Milliseconds = 8
        _ = governor.budget(for: input, now: 0)
        input.phase = .armed
        let idle = governor.budget(for: input, now: 1)
        XCTAssertEqual(idle.renderFPS, 0)
        XCTAssertEqual(idle.captureFPS, 0)
        input.phase = .active
        input.gpuP95Milliseconds = nil
        XCTAssertEqual(governor.budget(for: input, now: 1.1).renderFPS, 120)

        input.gpuP95Milliseconds = 8
        _ = governor.budget(for: input, now: 2)
        input.displayHz = 90
        input.gpuP95Milliseconds = nil
        XCTAssertEqual(governor.budget(for: input, now: 2.1).renderFPS, 90)
    }

    func testGovernorRestartsRecoveryAfterInvalidOrReversedClock() {
        for invalidTime in [Double.nan, .infinity, -.infinity, 0] {
            var governor = EnergyGovernor()
            var input = EnergyInput(phase: .active)
            input.displayHz = 120
            input.gpuP95Milliseconds = 8
            _ = governor.budget(for: input, now: 10)
            input.gpuP95Milliseconds = 4
            _ = governor.budget(for: input, now: 11)
            XCTAssertEqual(governor.budget(for: input, now: invalidTime).renderFPS, 60)
            XCTAssertEqual(governor.budget(for: input, now: 12).renderFPS, 60)
            XCTAssertEqual(governor.budget(for: input, now: 14).renderFPS, 120)
        }
    }

    func testGovernorPowerAndThermalProtectionDoNotCarryOldOverloadIntoNewBudget() {
        var governor = EnergyGovernor()
        var input = EnergyInput(phase: .active)
        input.displayHz = 120
        input.gpuP95Milliseconds = 8
        _ = governor.budget(for: input, now: 0)
        input.lowPower = true
        XCTAssertEqual(governor.budget(for: input, now: 1).maximumDrawableDimension, 1920)
        input.lowPower = false
        input.gpuP95Milliseconds = nil
        XCTAssertEqual(governor.budget(for: input, now: 2).renderFPS, 120)

        input.gpuP95Milliseconds = 8
        _ = governor.budget(for: input, now: 3)
        input.thermal = .serious
        XCTAssertEqual(governor.budget(for: input, now: 4).renderFPS, 15)
        input.thermal = .nominal
        input.gpuP95Milliseconds = nil
        XCTAssertEqual(governor.budget(for: input, now: 5).renderFPS, 120)
    }

    func testThermalCriticalClearsWithoutResumeAfterUserPause() {
        var governor = EnergyGovernor()
        var input = EnergyInput(phase: .active)
        input.thermal = .critical
        XCTAssertTrue(governor.budget(for: input, now: 1).requiresClear)
        input.phase = .disabled
        input.thermal = .nominal
        let paused = governor.budget(for: input, now: 2)
        XCTAssertFalse(paused.allowCapture)
        XCTAssertFalse(paused.allowRender)
        XCTAssertEqual(paused.pollingHz, 0)
    }

    func testPausedHiddenHasZeroWork() {
        let budget = EnergyPolicy.budget(for: EnergyInput(phase: .disabled))
        XCTAssertEqual(budget.pollingHz, 0)
        XCTAssertEqual(budget.captureFPS, 0)
        XCTAssertEqual(budget.renderFPS, 0)
        XCTAssertFalse(budget.allowCapture)
        XCTAssertFalse(budget.allowRender)
    }

    func testArmedHasResponsive30HzAndNoGPUCapture() {
        let budget = EnergyPolicy.budget(for: EnergyInput(phase: .armed))
        XCTAssertEqual(budget.pollingHz, 30)
        XCTAssertEqual(budget.captureFPS, 0)
        XCTAssertEqual(budget.renderFPS, 0)
    }

    func testLowPowerAndThermalBudgets() {
        var input = EnergyInput(phase: .active)
        input.lowPower = true
        XCTAssertEqual(EnergyPolicy.budget(for: input).renderFPS, 30)
        XCTAssertEqual(EnergyPolicy.budget(for: input).captureFPS, 20)
        input.thermal = .serious
        XCTAssertEqual(EnergyPolicy.budget(for: input).renderFPS, 15)
        XCTAssertEqual(EnergyPolicy.budget(for: input).captureFPS, 10)
        input.thermal = .critical
        XCTAssertTrue(EnergyPolicy.budget(for: input).requiresClear)
        XCTAssertFalse(EnergyPolicy.budget(for: input).allowCapture)
    }

    func testHiddenPreviewNeverKeepsPollingOrRenderingAlive() {
        var input = EnergyInput(phase: .disabled)
        input.previewMoving = true
        input.previewFollowsLid = true
        let hidden = EnergyPolicy.budget(for: input)
        XCTAssertEqual(hidden.renderFPS, 0)
        XCTAssertEqual(hidden.pollingHz, 0)
        input.studioVisible = true
        XCTAssertEqual(EnergyPolicy.budget(for: input).pollingHz, 30)
        XCTAssertTrue(EnergyPolicy.budget(for: input).allowRender)
        XCTAssertFalse(EnergyPolicy.budget(for: input).allowCapture)
    }
}

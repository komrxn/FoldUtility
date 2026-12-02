import XCTest

@testable import FoldCore

final class EffectStateTests: XCTestCase {
    func testThirtyHzReadingsProduceEvenLowLatencyMotionAt120Hz() {
        var machine = EffectStateMachine()
        machine.holdEffect = true
        _ = machine.reduce(.enable, now: 0)
        _ = machine.reduce(.sample(LidSample(degrees: 95, timestamp: 0)), now: 0)
        _ = machine.reduce(.sample(LidSample(degrees: 93, timestamp: 1.0 / 30)), now: 1.0 / 30)
        _ = machine.reduce(.captureReady(generation: machine.generation), now: 1.0 / 30)
        var angles: [Double] = []
        for frame in 5...100 {
            let t = Double(frame) / 120
            if frame.isMultiple(of: 4) {
                _ = machine.reduce(.sample(LidSample(degrees: 95 - 60 * t, timestamp: t)), now: t)
            }
            _ = machine.reduce(.tick, now: t)
            if frame >= 24 {
                angles.append(machine.renderAngle)
                XCTAssertEqual(
                    machine.renderAngle, 95 - 60 * t, accuracy: 1.2,
                    "Smoothing must not reintroduce noticeable tracking lag")
            }
        }
        let steps = zip(angles, angles.dropFirst()).map { $0 - $1 }
        XCTAssertGreaterThan(steps.min() ?? 0, 0.25, "Every display frame should move")
        XCTAssertLessThan(steps.max() ?? 100, 0.8, "No sensor-sized jumps between display frames")
    }

    func testStoppedLidSettlesWithoutContinuingToPredictMotion() {
        var machine = activeMachine(hold: true)
        for frame in 1...96 {
            let t = 0.2 + Double(frame) / 120
            if frame.isMultiple(of: 4) {
                let angle = t < 0.4 ? 90 - (t - 0.2) * 60 : 78
                _ = machine.reduce(.sample(LidSample(degrees: angle, timestamp: t)), now: t)
            }
            _ = machine.reduce(.tick, now: t)
            if t >= 0.55 { XCTAssertEqual(machine.renderAngle, 78, accuracy: 0.15) }
            XCTAssertGreaterThanOrEqual(machine.renderAngle, 77, "Prediction must be bounded on stopping")
        }
    }

    func testGestureKeepsItsStartingPlaneWhenBeginningBelowConfiguredAngle() {
        var machine = EffectStateMachine()
        machine.tuning.workingAngle = 120
        _ = machine.reduce(.enable, now: 0)
        _ = machine.reduce(.sample(LidSample(degrees: 108, timestamp: 0)), now: 0)
        _ = machine.reduce(.sample(LidSample(degrees: 106, timestamp: 0.033)), now: 0.033)
        XCTAssertEqual(machine.referenceAngle, 108)
        _ = machine.reduce(.sample(LidSample(degrees: 80, timestamp: 0.1)), now: 0.1)
        _ = machine.reduce(.captureReady(generation: machine.generation), now: 0.12)
        XCTAssertEqual(machine.referenceAngle, 108, "Virtual plane must not follow the lid")
        XCTAssertTrue(
            machine.reduce(.sample(LidSample(degrees: 109, timestamp: 0.2)), now: 0.2)
                .contains(.hideOverlay))
        XCTAssertEqual(machine.phase, .armed)
    }

    func testPrimesWhileClosingBeforeThresholdWithoutShowingEffect() {
        var machine = EffectStateMachine()
        _ = machine.reduce(.enable, now: 0)
        _ = machine.reduce(.sample(LidSample(degrees: 110, timestamp: 0)), now: 0)
        XCTAssertTrue(
            machine.reduce(.sample(LidSample(degrees: 108, timestamp: 0.033)), now: 0.033).startsCapture)
        XCTAssertTrue(machine.reduce(.captureReady(generation: machine.generation), now: 0.1).isEmpty)
        XCTAssertEqual(machine.phase, .preparing)
        _ = machine.reduce(.sample(LidSample(degrees: 97, timestamp: 0.2)), now: 0.2)
        let commands = machine.reduce(.sample(LidSample(degrees: 94, timestamp: 0.233)), now: 0.233)
        XCTAssertEqual(machine.phase, .active)
        XCTAssertTrue(commands.contains(.render(angleDegrees: 94, opacity: 1)))
    }
    func testFirstFrameUsesCurrentAngleWithoutCatchupAnimation() {
        var machine = preparingMachine()
        _ = machine.reduce(.sample(LidSample(degrees: 70, timestamp: 0.25)), now: 0.25)
        XCTAssertTrue(
            machine.reduce(.captureReady(generation: machine.generation), now: 0.3)
                .contains(.render(angleDegrees: 70, opacity: 1)))
        _ = machine.reduce(.sample(LidSample(degrees: 60, timestamp: 0.333)), now: 0.333)
        _ = machine.reduce(.tick, now: 0.35)
        XCTAssertLessThan(machine.renderAngle, 70, "First display frame must react immediately")
        for frame in 1...12 {
            let t = 0.35 + Double(frame) / 120
            _ = machine.reduce(.sample(LidSample(degrees: 60, timestamp: t)), now: t)
            _ = machine.reduce(.tick, now: t)
        }
        XCTAssertEqual(machine.renderAngle, 60, accuracy: 0.2)
    }
    func testPrimingStopsWhenOpeningOrStationaryAboveThresholdEvenInHoldMode() {
        var machine = EffectStateMachine()
        machine.holdEffect = true
        _ = machine.reduce(.enable, now: 0)
        _ = machine.reduce(.sample(LidSample(degrees: 110, timestamp: 0)), now: 0)
        _ = machine.reduce(.sample(LidSample(degrees: 108, timestamp: 0.033)), now: 0.033)
        _ = machine.reduce(.captureReady(generation: machine.generation), now: 0.1)
        for index in 1...8 {
            let t = 0.1 + Double(index) / 10
            _ = machine.reduce(.sample(LidSample(degrees: 108, timestamp: t)), now: t)
            _ = machine.reduce(.tick, now: t)
        }
        XCTAssertEqual(machine.phase, .armed)
        _ = machine.reduce(.sample(LidSample(degrees: 105, timestamp: 1)), now: 1)
        XCTAssertEqual(machine.phase, .preparing)
        XCTAssertTrue(
            machine.reduce(.sample(LidSample(degrees: 106, timestamp: 1.033)), now: 1.033).contains(
                .hideOverlay))
        XCTAssertEqual(machine.phase, .armed)
    }
    func testHistoricalReadAfterResumeCannotStartCapture() {
        var machine = EffectStateMachine()
        _ = machine.reduce(.enable, now: 10)
        _ = machine.reduce(.sample(LidSample(degrees: 95, timestamp: 1)), now: 10)
        XCTAssertFalse(machine.reduce(.sample(LidSample(degrees: 90, timestamp: 1.1)), now: 10).startsCapture)
        XCTAssertEqual(machine.phase, .armed)
    }

    func testInvalidAngleAtRepeatedTimestampCannotStartCapture() {
        var machine = EffectStateMachine()
        _ = machine.reduce(.enable, now: 0)
        _ = machine.reduce(.sample(LidSample(degrees: 152, timestamp: 0)), now: 0)
        _ = machine.reduce(.sample(LidSample(degrees: 150, timestamp: 0.1)), now: 0.1)
        let generation = machine.generation
        XCTAssertFalse(
            machine.reduce(.sample(LidSample(degrees: -10, timestamp: 0.1)), now: 0.1).startsCapture)
        XCTAssertEqual(machine.generation, generation)
    }

    func testFutureTimestampDoesNotPoisonLaterValidMotion() {
        var machine = EffectStateMachine()
        _ = machine.reduce(.enable, now: 0)
        _ = machine.reduce(.sample(LidSample(degrees: 95, timestamp: 0)), now: 0)
        _ = machine.reduce(.sample(LidSample(degrees: 90, timestamp: 1000)), now: 0.1)
        XCTAssertTrue(machine.reduce(.sample(LidSample(degrees: 90, timestamp: 0.2)), now: 0.2).startsCapture)
    }

    func testTransientCaptureRetryDoesNotRestartBeforeOneSecond() {
        var machine = preparingMachine()
        _ = machine.reduce(.captureFailed(requiresUserAction: false), now: 0.3)
        _ = machine.reduce(.tick, now: 1.299)
        XCTAssertEqual(machine.phase, .needsAttention)
        _ = machine.reduce(.tick, now: 1.301)
        XCTAssertEqual(machine.phase, .armed)
    }

    func testCloseRequiresTwoDegreesWithin250ms() {
        var machine = EffectStateMachine()
        _ = machine.reduce(.enable, now: 0)
        _ = machine.reduce(.sample(LidSample(degrees: 95, timestamp: 0)), now: 0)
        XCTAssertFalse(
            machine.reduce(.sample(LidSample(degrees: 94, timestamp: 0.1)), now: 0.1).startsCapture)
        XCTAssertTrue(machine.reduce(.sample(LidSample(degrees: 93, timestamp: 0.2)), now: 0.2).startsCapture)
        XCTAssertEqual(machine.phase, .preparing)
    }

    func testStationaryPartiallyClosedLidDoesNotStartEffect() {
        var machine = EffectStateMachine()
        _ = machine.reduce(.enable, now: 0)
        for index in 0...10 {
            let now = Double(index) / 10
            XCTAssertFalse(
                machine.reduce(.sample(LidSample(degrees: 60, timestamp: now)), now: now).startsCapture)
        }
        XCTAssertEqual(machine.phase, .armed)
    }

    func testStillnessClearsAfter700msAnd150msFade() {
        var machine = activeMachine()
        for index in 3...9 {
            let now = Double(index) / 10
            _ = machine.reduce(.sample(LidSample(degrees: 90, timestamp: now)), now: now)
            _ = machine.reduce(.tick, now: now)
        }
        XCTAssertEqual(machine.phase, .settling)
        let commands = machine.reduce(.tick, now: 1.051)
        XCTAssertTrue(commands.contains(.stopCapture))
        XCTAssertTrue(commands.contains(.hideOverlay))
        XCTAssertEqual(machine.phase, .armed)
        XCTAssertFalse(
            machine.reduce(.sample(LidSample(degrees: 90, timestamp: 1.1)), now: 1.1).startsCapture)
    }

    func testSuccessfulSessionsDoNotConsumeRetryLimit() {
        var machine = EffectStateMachine()
        _ = machine.reduce(.enable, now: 0)
        for cycle in 0..<6 {
            let t = Double(cycle) * 2
            _ = machine.reduce(.sample(LidSample(degrees: 90, timestamp: t)), now: t)
            XCTAssertTrue(
                machine.reduce(.sample(LidSample(degrees: 87, timestamp: t + 0.1)), now: t + 0.1)
                    .startsCapture)
            _ = machine.reduce(.captureReady(generation: machine.generation), now: t + 0.2)
            for index in 3...9 {
                let now = t + Double(index) / 10
                _ = machine.reduce(.sample(LidSample(degrees: 87, timestamp: now)), now: now)
                _ = machine.reduce(.tick, now: now)
            }
            _ = machine.reduce(.tick, now: t + 1.1)
            XCTAssertEqual(machine.phase, .armed)
        }
    }
    func testOpeningDuringStillnessFadeClearsImmediately() {
        var machine = activeMachine()
        for index in 3...9 {
            let now = Double(index) / 10
            _ = machine.reduce(.sample(LidSample(degrees: 90, timestamp: now)), now: now)
            _ = machine.reduce(.tick, now: now)
        }
        XCTAssertEqual(machine.phase, .settling)
        let commands = machine.reduce(.sample(LidSample(degrees: 95, timestamp: 0.91)), now: 0.91)
        XCTAssertTrue(commands.contains(.hideOverlay))
        XCTAssertEqual(machine.phase, .armed)
    }

    func testHoldModeKeepsLiveEffect() {
        var machine = activeMachine(hold: true)
        for index in 3...20 {
            let now = Double(index) / 10
            _ = machine.reduce(.sample(LidSample(degrees: 90, timestamp: now)), now: now)
            _ = machine.reduce(.tick, now: now)
        }
        XCTAssertEqual(machine.phase, .active)
    }

    func testOldCompletionAfterSleepIsIgnored() {
        var machine = preparingMachine()
        let oldGeneration = machine.generation
        XCTAssertTrue(machine.reduce(.sleep, now: 0.3).contains(.hideOverlay))
        XCTAssertTrue(machine.reduce(.captureReady(generation: oldGeneration), now: 0.4).isEmpty)
        XCTAssertEqual(machine.phase, .suspended)
    }

    func testPauseNeverAutoResumes() {
        var machine = activeMachine()
        _ = machine.reduce(.pause, now: 0.3)
        _ = machine.reduce(.sleep, now: 0.4)
        _ = machine.reduce(.resume, now: 1)
        XCTAssertEqual(machine.phase, .disabled)
        XCTAssertFalse(machine.enabledIntent)
    }

    func testRedundantResumeDoesNotAbandonActiveCapture() {
        var machine = activeMachine()
        _ = machine.reduce(.resume, now: 0.3)
        XCTAssertEqual(machine.phase, .active)
    }

    func testSameAngleIsNotStaleUntil500msWithoutRead() {
        var machine = activeMachine(hold: true)
        _ = machine.reduce(.sample(LidSample(degrees: 90, timestamp: 0.6)), now: 0.6)
        XCTAssertFalse(machine.reduce(.tick, now: 1.099).contains(.hideOverlay))
        XCTAssertTrue(machine.reduce(.tick, now: 1.101).contains(.hideOverlay))
        XCTAssertEqual(machine.phase, .needsAttention)
    }

    func testCaptureFailuresAreBoundedAndPermissionNeedsManualEnable() {
        var machine = preparingMachine()
        _ = machine.reduce(.captureFailed(requiresUserAction: true), now: 0.3)
        _ = machine.reduce(.resume, now: 2)
        XCTAssertEqual(machine.phase, .needsAttention)
        _ = machine.reduce(.enable, now: 3)
        XCTAssertEqual(machine.phase, .armed)
    }

    func test100InterruptCyclesNeverLeaveLiveWork() {
        for index in 0..<100 {
            var machine = activeMachine()
            let commands = machine.reduce(index.isMultiple(of: 2) ? .pause : .sleep, now: 0.3)
            XCTAssertTrue(commands.contains(.stopCapture))
            XCTAssertTrue(commands.contains(.hideOverlay))
            XCTAssertFalse(
                machine.phase == .active || machine.phase == .preparing || machine.phase == .settling)
        }
    }

    private func preparingMachine() -> EffectStateMachine {
        var machine = EffectStateMachine()
        _ = machine.reduce(.enable, now: 0)
        _ = machine.reduce(.sample(LidSample(degrees: 95, timestamp: 0)), now: 0)
        _ = machine.reduce(.sample(LidSample(degrees: 90, timestamp: 0.2)), now: 0.2)
        return machine
    }

    private func activeMachine(hold: Bool = false) -> EffectStateMachine {
        var machine = preparingMachine()
        machine.holdEffect = hold
        _ = machine.reduce(.captureReady(generation: machine.generation), now: 0.2)
        return machine
    }
}

extension Array where Element == EffectCommand {
    fileprivate var startsCapture: Bool {
        contains {
            if case .startCapture = $0 { return true }
            return false
        }
    }
}

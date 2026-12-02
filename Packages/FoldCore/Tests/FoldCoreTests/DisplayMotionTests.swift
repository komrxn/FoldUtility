import XCTest

@testable import FoldCore

final class DisplayMotionTests: XCTestCase {
    func testIntegerSensorReadingsDoNotMakeSlowClosingReverseOrJump() {
        for speed in [6.0, 12.0] {
            var motion = DisplayMotion()
            motion.reset(to: 95)
            var angles: [Double] = []
            for frame in 0...300 {
                let now = Double(frame) / 120
                if frame.isMultiple(of: 4) {
                    motion.ingest(LidSample(degrees: (95 - speed * now).rounded(), timestamp: now))
                }
                let angle = motion.advance(now: now, dt: 1.0 / 120, maximumAngle: 95)
                if frame >= 60 { angles.append(angle) }
            }
            let steps = zip(angles, angles.dropFirst()).map { $0 - $1 }
            XCTAssertGreaterThan(steps.min() ?? 0, 0, "Closing must not briefly move the desktop backwards")
            XCTAssertLessThan(
                steps.max() ?? 1, speed / 120 * 2, "Quantized readings must not produce visible jumps")
        }
    }

    func testStoppedReadingsSettleAndMissingReadingsCannotKeepPredicting() {
        var motion = DisplayMotion()
        motion.reset(to: 95)
        for frame in 0...120 {
            let now = Double(frame) / 120
            if frame.isMultiple(of: 4), frame <= 60 {
                motion.ingest(LidSample(degrees: (95 - 12 * min(now, 0.25)).rounded(), timestamp: now))
            }
            let angle = motion.advance(now: now, dt: 1.0 / 120, maximumAngle: 95)
            if frame >= 90 { XCTAssertEqual(angle, 92, accuracy: 0.02) }
        }
    }

    func testQuantizedGesturesSettlePromptlyWhenTheLidStops() {
        for speed in [6.0, 12.0, 24.0, 30.0, 60.0] {
            var motion = DisplayMotion()
            motion.reset(to: 95)
            let stoppedAngle = 95 - speed
            for frame in 0...180 {
                let now = Double(frame) / 120
                if frame.isMultiple(of: 4) {
                    motion.ingest(
                        LidSample(degrees: (95 - speed * min(now, 1)).rounded(), timestamp: now))
                }
                let angle = motion.advance(now: now, dt: 1.0 / 120, maximumAngle: 95)
                if frame >= 150 {
                    XCTAssertEqual(
                        angle, stoppedAngle, accuracy: 0.15, "Stopped \(speed)°/s gesture must settle")
                }
                XCTAssertGreaterThanOrEqual(
                    angle, stoppedAngle - 1.1, "Stopping prediction must remain bounded")
            }
        }
    }

    func testSensorTimingJitterDoesNotInterruptSteadyClosing() {
        var motion = DisplayMotion()
        motion.reset(to: 95)
        let readFrames: Set<Int> = [
            0, 5, 8, 12, 16, 19, 22, 25, 30, 35, 39, 44, 48, 52, 55, 59,
            63, 66, 71, 75, 80, 85, 90, 93, 96, 101, 106, 111, 116, 120,
            125, 130, 135, 138, 142, 146, 149, 153, 157, 161, 165, 170,
            173, 176, 181, 186, 190, 193, 196, 201, 204, 209, 213, 217,
            220, 225, 230, 235, 240,
        ]
        var previous = 95.0
        var minimumStep = Double.infinity
        for frame in 0...240 {
            let now = Double(frame) / 120
            if readFrames.contains(frame) {
                motion.ingest(LidSample(degrees: (95 - 12 * now).rounded(), timestamp: now))
            }
            let angle = motion.advance(now: now, dt: 1.0 / 120, maximumAngle: 95)
            if frame >= 60 { minimumStep = min(minimumStep, previous - angle) }
            previous = angle
        }
        XCTAssertGreaterThan(
            minimumStep, 0, "A delayed integer-degree reading must not be mistaken for a stopped lid")
    }
}

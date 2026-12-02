import Foundation

/// Reconstructs continuous motion from quantized HID readings. Prediction is
/// limited to one read interval plus 7 ms of spring compensation; it
/// cannot keep extrapolating if readings stop. No timers or platform state.
public struct DisplayMotion {
    private var sample: LidSample?
    private var trackedAngle = 95.0
    private var measuredVelocity = 0.0
    private var lastMovement: (time: Double, velocity: Double)?
    private var velocity = 0.0
    public private(set) var value = 95.0

    public init() {}

    public mutating func ingest(_ next: LidSample) {
        if let previous = sample {
            let dt = next.timestamp - previous.timestamp
            guard dt > 0 else { return }
            if dt <= 0.1 {
                let rate = min(240, max(-240, (next.degrees - previous.degrees) / dt))
                // Direction reversals must not continue predicting the old motion.
                if rate * measuredVelocity < 0 { measuredVelocity = 0 }
                if rate != 0 { lastMovement = (next.timestamp, measuredVelocity) }
                let missedTransition =
                    lastMovement.map {
                        next.timestamp - $0.time >= 1.25 / max(1, abs($0.velocity))
                    } ?? false
                if rate == 0 && (abs(measuredVelocity) >= 40 || missedTransition) {
                    // Allow 25% polling jitter past the next integer-degree transition before treating
                    // repeated slow readings as a stop; fast reads change every poll.
                    trackedAngle = next.degrees
                    measuredVelocity = 0
                } else {
                    let predicted = trackedAngle + measuredVelocity * dt
                    let residual = next.degrees - predicted
                    // Estimate position AND velocity. Differencing integer degrees
                    // makes slow motion alternate between zero and 30 degrees/s.
                    let fast = abs(next.degrees - previous.degrees) >= 1.5
                    trackedAngle = predicted + (fast ? 0.7 : 0.3) * residual
                    measuredVelocity = min(
                        240, max(-240, measuredVelocity + (fast ? 0.4 : 0.1) * residual / dt))
                }
            } else {
                trackedAngle = next.degrees
                measuredVelocity = 0
                lastMovement = nil
            }
        } else {
            trackedAngle = next.degrees
        }
        sample = next
    }

    public mutating func reset(to angle: Double) {
        value = angle
        trackedAngle = angle
        velocity = 0
        measuredVelocity = 0
        lastMovement = nil
    }

    public mutating func advance(now: Double, dt: Double, maximumAngle: Double) -> Double {
        guard let sample, dt > 0 else { return value }
        let age = max(0, now - sample.timestamp)
        let prediction =
            age <= 0.05
            ? min(4, max(-4, measuredVelocity * (0.007 + min(age, 1.0 / 30)))) : 0
        let position = age <= 0.05 ? trackedAngle : sample.degrees
        let target = min(maximumAngle, max(0, position + prediction))
        // Analytic critically damped spring: continuous position and velocity,
        // stable at 15/30/60/120 Hz and after a delayed frame.
        let frequency = 80.0
        let displacement = value - target
        let impulse = (velocity + frequency * displacement) * dt
        let decay = exp(-frequency * dt)
        value = target + (displacement + impulse) * decay
        velocity = (velocity - frequency * impulse) * decay
        value = min(maximumAngle, max(0, value))
        if abs(value - sample.degrees) < 0.001 && abs(velocity) < 0.01 && abs(prediction) < 0.001 {
            value = sample.degrees
            velocity = 0
        }
        return value
    }
}

import Foundation

public enum EffectPhase: Sendable {
    case disabled, armed, preparing, active, settling, suspended, needsAttention
}

public enum AttentionReason: Equatable, Sendable { case sensor, capture, thermal }

public enum EffectEvent: Sendable {
    case enable, pause, sleep, sessionLost, resume, tick
    case sample(LidSample)
    case sensorStatus(SensorStatus)
    case captureReady(generation: UInt64)
    case captureFailed(requiresUserAction: Bool)
    case thermalCritical
}

public enum EffectCommand: Equatable, Sendable {
    case startCapture(generation: UInt64)
    case stopCapture, hideOverlay, arm
    case render(angleDegrees: Double, opacity: Double)
    case attention(AttentionReason)
}

/// Desktop lifecycle owns no timers or framework resources. The adapter supplies a monotonic clock.
public struct EffectStateMachine {
    public private(set) var phase: EffectPhase = .disabled
    public private(set) var generation: UInt64 = 0
    public private(set) var enabledIntent = false
    public var tuning = Tuning()
    public var holdEffect = false
    public private(set) var renderAngle: Double = 95
    public private(set) var referenceAngle: Double = 95
    private var estimator = MotionEstimator()
    private var displayMotion = DisplayMotion()
    private var lastTick: TimeInterval?
    private var fadeStarted: TimeInterval?
    private var requiresUserAction = false
    private var retryAfter: TimeInterval = 0
    private var attempts = 0
    private var capturePrimed = false
    public init() {}

    public mutating func reduce(_ event: EffectEvent, now: TimeInterval) -> [EffectCommand] {
        guard now.isFinite, now >= 0 else { return [] }
        tuning = tuning.sanitized()
        switch event {
        case .enable:
            enabledIntent = true
            requiresUserAction = false
            attempts = 0
            estimator = MotionEstimator()
            displayMotion = DisplayMotion()
            let commands = clear(to: .armed)
            return commands + [.arm]
        case .pause:
            enabledIntent = false
            requiresUserAction = false
            estimator = MotionEstimator()
            displayMotion = DisplayMotion()
            return clear(to: .disabled)
        case .sleep, .sessionLost:
            estimator = MotionEstimator()
            displayMotion = DisplayMotion()
            return clear(to: .suspended)
        case .resume:
            guard enabledIntent else {
                phase = .disabled
                return []
            }
            guard !requiresUserAction else { return [] }
            guard phase == .suspended || phase == .needsAttention else { return [] }
            estimator = MotionEstimator()
            displayMotion = DisplayMotion()
            phase = .armed
            return [.arm]
        case .thermalCritical:
            let commands = clear(to: .suspended)
            return commands + [.attention(.thermal)]
        case .sensorStatus(let status):
            if status == .connected {
                if phase == .needsAttention, enabledIntent, !requiresUserAction, now >= retryAfter {
                    phase = .armed
                    return [.arm]
                }
                return []
            }
            guard enabledIntent, phase != .suspended else { return [] }
            if case .denied = status { requiresUserAction = true }
            return clear(to: .needsAttention) + [.attention(.sensor)]
        case .sample(let sample):
            guard sample.degrees.isFinite, (0...180).contains(sample.degrees), sample.timestamp.isFinite,
                sample.timestamp >= 0, sample.timestamp <= now + 1e-9, now - sample.timestamp <= 0.5
            else { return [] }
            let motion = estimator.ingest(sample)
            guard motion.lastSuccessfulRead == sample.timestamp, enabledIntent, !requiresUserAction else {
                return []
            }
            displayMotion.ingest(sample)
            if phase == .armed, motion.direction == .closing, motion.closingDegrees250ms >= 2,
                now >= retryAfter, attempts < 3
            {
                generation &+= 1
                attempts += 1
                phase = .preparing
                capturePrimed = false
                // Freeze the plane before this gesture, even if the user
                // started closing below their configured working angle.
                referenceAngle = max(
                    40,
                    min(
                        tuning.workingAngle,
                        sample.degrees + motion.closingDegrees250ms))
                renderAngle = referenceAngle
                lastTick = now
                return [.startCapture(generation: generation)]
            }
            if (phase == .active || phase == .settling) && sample.degrees >= referenceAngle
                || (phase == .preparing && motion.direction == .opening
                    && sample.degrees >= referenceAngle)
            {
                attempts = 0
                return clear(to: .armed) + [.arm]
            }
            if phase == .preparing, capturePrimed, sample.degrees < referenceAngle {
                phase = .active
                attempts = 0
                renderAngle = sample.degrees
                displayMotion.reset(to: renderAngle)
                lastTick = now
                return [.render(angleDegrees: renderAngle, opacity: 1)]
            }
            if phase == .settling, motion.direction == .closing, motion.range700ms > 1 {
                phase = .active
                fadeStarted = nil
            }
            return []
        case .captureReady(let request):
            guard request == generation, phase == .preparing else { return [] }
            capturePrimed = true
            guard let angle = estimator.state.latestAngle, angle < referenceAngle else { return [] }
            phase = .active
            attempts = 0
            lastTick = now
            renderAngle = angle
            displayMotion.reset(to: angle)
            return [.render(angleDegrees: renderAngle, opacity: 1)]
        case .captureFailed(let userAction):
            requiresUserAction = userAction
            retryAfter = now + 1
            return clear(to: .needsAttention) + [.attention(.capture)]
        case .tick:
            if phase == .needsAttention, enabledIntent, !requiresUserAction, attempts < 3, now >= retryAfter {
                phase = .armed
                estimator = MotionEstimator()
                displayMotion = DisplayMotion()
                return [.arm]
            }
            guard phase == .active || phase == .settling || phase == .preparing else { return [] }
            let motion = estimator.state
            guard let read = motion.lastSuccessfulRead, now - read <= 0.5 else {
                return clear(to: .needsAttention) + [.attention(.sensor)]
            }
            if phase == .preparing {
                if (motion.latestAngle ?? 0) >= referenceAngle,
                    now - (motion.lastMovementTime ?? now) >= 0.7 - 1e-9
                {
                    attempts = 0
                    return clear(to: .armed) + [.arm]
                }
                return []
            }
            let dt = min(0.1, max(0, now - (lastTick ?? now)))
            lastTick = now
            renderAngle = displayMotion.advance(now: now, dt: dt, maximumAngle: referenceAngle)
            if phase == .active, !holdEffect, motion.range700ms <= 1,
                now - (motion.lastMovementTime ?? now) >= 0.7 - 1e-9
            {
                phase = .settling
                fadeStarted = now
            }
            let opacity = phase == .settling ? max(0, 1 - (now - (fadeStarted ?? now)) / 0.15) : 1
            if opacity <= 0 { return clear(to: .armed) + [.arm] }
            return [.render(angleDegrees: renderAngle, opacity: opacity)]
        }
    }

    private mutating func clear(to phase: EffectPhase) -> [EffectCommand] {
        generation &+= 1
        self.phase = phase
        lastTick = nil
        fadeStarted = nil
        capturePrimed = false
        return [.stopCapture, .hideOverlay]
    }
}

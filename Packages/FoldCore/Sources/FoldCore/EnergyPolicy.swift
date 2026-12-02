public enum ThermalLevel: Sendable { case nominal, fair, serious, critical }

public struct EnergyInput {
    public var phase: EffectPhase
    public var studioVisible = false
    public var previewMoving = false
    public var previewFollowsLid = false
    public var lowPower = false
    public var thermal: ThermalLevel = .nominal
    public var displayHz = 60
    public var gpuP95Milliseconds: Double?
    /// Retained for source compatibility; EnergyGovernor tracks recovery evidence.
    public var stableBudgetSeconds: Double = 0
    public init(phase: EffectPhase) { self.phase = phase }
}

public struct WorkBudget: Equatable {
    public let pollingHz: Int
    public let captureFPS: Int
    public let renderFPS: Int
    public let allowCapture: Bool
    public let allowRender: Bool
    public let requiresClear: Bool
    public let blurResolution: Int
    /// Zero means native resolution.
    public let maximumDrawableDimension: Int
}

public enum EnergyPolicy {
    public static func budget(for input: EnergyInput) -> WorkBudget {
        let nativeFPS = nativeFrameRate(for: input)
        let overloaded =
            validGPUMilliseconds(for: input).map {
                $0 > overloadBudgetMilliseconds(nativeFPS: nativeFPS)
            } ?? false
        return budget(for: input, frameRate: overloaded ? max(1, nativeFPS / 2) : nativeFPS)
    }

    fileprivate static func nativeFrameRate(for input: EnergyInput) -> Int {
        input.displayHz > 0 ? input.displayHz : 60
    }

    fileprivate static func validGPUMilliseconds(for input: EnergyInput) -> Double? {
        guard let gpu = input.gpuP95Milliseconds, gpu.isFinite, gpu >= 0 else { return nil }
        return gpu
    }

    fileprivate static func overloadBudgetMilliseconds(nativeFPS: Int) -> Double {
        // Leave a quarter of the native frame deadline for capture and presentation.
        750 / Double(nativeFPS)
    }

    fileprivate static func budget(for input: EnergyInput, frameRate: Int) -> WorkBudget {
        let suspended = input.phase == .suspended || input.thermal == .critical
        let preview = input.studioVisible && input.previewMoving && !suspended
        let active = input.phase == .active || input.phase == .settling
        let capturing = (active || input.phase == .preparing) && !suspended
        let rendering = (active || preview) && !suspended
        var polling = 0
        if !suspended {
            if capturing || input.studioVisible {
                polling = 30
            } else if input.phase == .armed || input.phase == .needsAttention || input.studioVisible {
                polling = input.phase == .armed ? 30 : 10
            }
        }
        var renderFPS = frameRate
        var captureFPS = frameRate
        if input.lowPower {
            renderFPS = min(renderFPS, 30)
            captureFPS = min(captureFPS, 20)
        }
        if input.thermal == .serious {
            renderFPS = min(renderFPS, 15)
            captureFPS = min(captureFPS, 10)
        }
        return WorkBudget(
            pollingHz: polling, captureFPS: capturing ? captureFPS : 0,
            renderFPS: rendering ? renderFPS : 0, allowCapture: capturing,
            allowRender: rendering, requiresClear: input.thermal == .critical,
            blurResolution: input.thermal == .serious ? 1280 : (input.lowPower ? 1920 : 2560),
            maximumDrawableDimension: input.thermal == .serious ? 1280 : (input.lowPower ? 1920 : 0)
        )
    }
}

/// Start at native refresh; only measured overload requires consecutive evidence to recover.
public struct EnergyGovernor {
    private var reducedFrameRate = false
    private var safeSince: Double?
    private var lastTime: Double?
    private var displayHz: Int?
    public init() {}
    public mutating func budget(for input: EnergyInput, now: Double) -> WorkBudget {
        let nativeFPS = EnergyPolicy.nativeFrameRate(for: input)
        let working =
            input.phase == .active || input.phase == .settling
            || (input.studioVisible && input.previewMoving)
        let eligible =
            working && input.phase != .suspended && !input.lowPower
            && (input.thermal == .nominal || input.thermal == .fair)
        if !eligible || displayHz != nativeFPS {
            reducedFrameRate = false
            safeSince = nil
        }
        displayHz = nativeFPS
        let validTime = now.isFinite && now >= 0 && lastTime.map({ now >= $0 }) != false
        if eligible, let gpu = EnergyPolicy.validGPUMilliseconds(for: input) {
            if gpu > EnergyPolicy.overloadBudgetMilliseconds(nativeFPS: nativeFPS) {
                reducedFrameRate = true
                safeSince = nil
            } else if reducedFrameRate && validTime && gpu <= 600 / Double(nativeFPS) {
                if let safeSince {
                    if now - safeSince >= 2 {
                        reducedFrameRate = false
                        self.safeSince = nil
                    }
                } else {
                    safeSince = now
                }
            } else {
                safeSince = nil
            }
        } else {
            safeSince = nil
        }
        lastTime = now.isFinite && now >= 0 ? now : nil
        return EnergyPolicy.budget(
            for: input, frameRate: reducedFrameRate ? max(1, nativeFPS / 2) : nativeFPS)
    }
}

public enum ResolutionBudget {
    public static func size(width: Int, height: Int, maximum: Int) -> SIMD2<Int> {
        guard width > 0, height > 0 else { return SIMD2(0, 0) }
        guard maximum > 0, max(width, height) > maximum else { return SIMD2(width, height) }
        let scale = Double(maximum) / Double(max(width, height))
        return SIMD2(
            max(1, Int((Double(width) * scale).rounded())),
            max(1, Int((Double(height) * scale).rounded())))
    }
}

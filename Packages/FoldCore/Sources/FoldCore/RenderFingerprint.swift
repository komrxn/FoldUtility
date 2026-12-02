public struct RenderFingerprint: Equatable {
    public var sourceSequence: UInt64
    public var sourceGeneration: UInt64 = 0
    public var sourceSize = SIMD2<Int>(0, 0)
    public var angleDegrees: Double
    public var opacity: Double
    public var tuning: Tuning
    public var style: EffectStyle
    public var drawableSize: SIMD2<Int>
    public var displayMeters = SIMD2<Double>(0.302, 0.189)
    public var blurQuality = 2560
    public init(
        sourceSequence: UInt64, angleDegrees: Double, opacity: Double, tuning: Tuning, style: EffectStyle,
        drawableSize: SIMD2<Int>
    ) {
        self.sourceSequence = sourceSequence
        self.angleDegrees = angleDegrees
        self.opacity = opacity
        self.tuning = tuning
        self.style = style
        self.drawableSize = drawableSize
    }
}

public struct RenderScheduler {
    private var last: RenderFingerprint?
    public init() {}
    public func needsDraw(_ fingerprint: RenderFingerprint, visible: Bool = true) -> Bool {
        visible && fingerprint.drawableSize.x > 0 && fingerprint.drawableSize.y > 0 && last != fingerprint
    }
    /// Commit the fingerprint only after the GPU command was successfully encoded.
    public mutating func didDraw(_ fingerprint: RenderFingerprint) { last = fingerprint }
    public mutating func invalidate() { last = nil }
}

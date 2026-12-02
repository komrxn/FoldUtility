import AppKit
import CoreVideo
import FoldCore
import MetalKit
import MetalPerformanceShaders
import os

/// Layout must match Params in Bend.metal (13 Float scalars, no implicit SIMD padding).
struct BendParameters {
    var perspective: Float = 0.5
    var blur: Float = 0.05
    var shadow: Float = 0.35
    var style: Float = 2
    var angleDegrees: Float = 95
    var workingAngle: Float = 95
    var stretch: Float = 0
    var blurStarts: Float = 0.25
    var blurSpread: Float = 0.35
    var displayWidthMeters: Float = 0.302
    var displayHeightMeters: Float = 0.189
    var outputHeight: Float = 600
    var opacity: Float = 1
}

/// Three aligned float4 rows, matching Projection in the Metal shader.
struct ProjectionUniforms {
    var x = SIMD4<Float>.zero
    var y = SIMD4<Float>.zero
    var denominator = SIMD4<Float>.zero
    init(_ p: BendParameters) {
        guard
            let projection = FoldGeometry.projection(
                angleDegrees: Double(p.angleDegrees),
                tuning: p.tuning,
                displayMeters: SIMD2(Double(p.displayWidthMeters), Double(p.displayHeightMeters)))
        else { return }
        func floats(_ v: SIMD4<Double>) -> SIMD4<Float> {
            SIMD4(Float(v.x), Float(v.y), Float(v.z), Float(v.w))
        }
        x = floats(projection.x)
        y = floats(projection.y)
        denominator = floats(projection.denominator)
    }
}

enum RendererFailure: LocalizedError {
    case allocation(String)
    case encoding
    case incompleteCommand
    case imageRepresentation(String)

    var errorDescription: String? {
        switch self {
        case .allocation(let resource): return "Could not allocate \(resource) for rendering."
        case .encoding: return "Could not create the preview render encoder."
        case .incompleteCommand: return "The preview GPU command did not complete successfully."
        case .imageRepresentation(let format): return "Could not create the preview \(format)."
        }
    }
}

final class BendRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let cache: CVMetalTextureCache
    private let fallback: MTLTexture
    private let blurCache: BlurCache
    private let gate = RenderInFlightGate()
    private let counters = RenderCounters()
    private var scheduler = RenderScheduler()
    private let requiresLiveFrame: Bool
    var blurQuality = 2560
    let frames: FrameStore
    var parameters: @MainActor () -> BendParameters = { BendParameters() }
    var beforeDraw: (@MainActor () -> Void)?
    var isVisible: @MainActor () -> Bool = { true }
    var onError: (@MainActor (Error) -> Void)?
    private let log = Logger(subsystem: "local.foldutility.app", category: "renderer")
    var metrics: RenderMetricsSnapshot {
        counters.snapshot(
            blurBuilds: blurCache.builds, allocations: blurCache.allocations + 1,
            latest: frames.snapshot.map { ObjectIdentifier($0.pixelBuffer) })
    }

    init(frames: FrameStore, preview: CGImage? = nil, requiresLiveFrame: Bool = false) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
            let library = device.makeDefaultLibrary()
        else { throw RendererFailure.allocation("Metal device/queue/library") }
        self.device = device
        self.queue = queue
        self.frames = frames
        self.requiresLiveFrame = requiresLiveFrame
        blurCache = try BlurCache(device: device)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "bendVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "bendFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        let cg: CGImage
        if let preview {
            cg = preview
        } else if requiresLiveFrame {
            guard
                let context = CGContext(
                    data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let image = context.makeImage()
            else { throw RendererFailure.allocation("placeholder") }
            cg = image
        } else {
            cg = try Self.previewImage()
        }
        let td = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: cg.width, height: cg.height, mipmapped: false)
        guard let texture = device.makeTexture(descriptor: td) else {
            throw RendererFailure.allocation("preview texture")
        }
        var pixels = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        try pixels.withUnsafeMutableBytes { bytes in
            guard
                let context = CGContext(
                    data: bytes.baseAddress, width: cg.width, height: cg.height, bitsPerComponent: 8,
                    bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let base = bytes.baseAddress
            else { throw RendererFailure.allocation("preview context") }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            texture.replace(
                region: MTLRegionMake2D(0, 0, cg.width, cg.height), mipmapLevel: 0, withBytes: base,
                bytesPerRow: cg.width * 4)
        }
        fallback = texture
        var created: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(nil, nil, device, nil, &created) == kCVReturnSuccess, let created
        else { throw RendererFailure.allocation("CVMetalTextureCache") }
        cache = created
        super.init()
    }
    func makeView() -> MTKView {
        let view = MTKView(frame: .zero, device: device)
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColorMake(0, 0, 0, 0)
        view.preferredFramesPerSecond = 60
        view.framebufferOnly = true
        view.delegate = self
        return view
    }
    func invalidateSurface() { scheduler.invalidate() }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { invalidateSurface() }
    func draw(in view: MTKView) {
        MainActor.assumeIsolated { beforeDraw?() }
        // The frame callback may have interrupted and released this surface.
        guard view.delegate != nil else { return }
        guard MainActor.assumeIsolated({ isVisible() }) else { return }
        let frame = frames.snapshot
        guard !requiresLiveFrame || frame != nil else { return }
        var p = MainActor.assumeIsolated { parameters() }.sanitized()
        p.outputHeight = Float(view.drawableSize.height)
        let size = SIMD2<Int>(Int(view.drawableSize.width), Int(view.drawableSize.height))
        guard scheduler.needsDraw(fingerprint(p, frame: frame, size: size)), gate.available,
            let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor
        else { return }
        do {
            _ = try submit(p, frame: frame, size: size, pass: pass, drawable: drawable, visible: true)
        } catch {
            log.error("Render failed: \(error.localizedDescription,privacy: .public)")
            MainActor.assumeIsolated { onError?(error) }
        }
    }
    /// Synthetic/offline QA reuses production submission without an NSWindow or live capture.
    func renderOffscreen(_ parameters: BendParameters, to target: MTLTexture, visible: Bool = true) throws
        -> MTLCommandBuffer?
    {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        var p = parameters.sanitized()
        p.outputHeight = Float(target.height)
        return try submit(
            p, frame: frames.snapshot, size: SIMD2(target.width, target.height), pass: pass, drawable: nil,
            visible: visible)
    }
    private func fingerprint(_ p: BendParameters, frame: CapturedFrame?, size: SIMD2<Int>)
        -> RenderFingerprint
    {
        var result = RenderFingerprint(
            sourceSequence: frame?.sequence ?? 0, angleDegrees: Double(p.angleDegrees),
            opacity: Double(p.opacity), tuning: p.tuning, style: EffectStyle.allCases[Int(p.style)],
            drawableSize: size)
        result.sourceGeneration = frame?.generation ?? 0
        result.sourceSize =
            frame.map { SIMD2(CVPixelBufferGetWidth($0.pixelBuffer), CVPixelBufferGetHeight($0.pixelBuffer)) }
            ?? SIMD2(fallback.width, fallback.height)
        result.displayMeters = SIMD2(Double(p.displayWidthMeters), Double(p.displayHeightMeters))
        result.blurQuality = blurQuality
        return result
    }
    private func submit(
        _ p: BendParameters, frame: CapturedFrame?, size: SIMD2<Int>, pass: MTLRenderPassDescriptor,
        drawable: MTLDrawable?, visible: Bool
    ) throws -> MTLCommandBuffer? {
        guard !requiresLiveFrame || frame != nil else { return nil }
        let fingerprint = fingerprint(p, frame: frame, size: size)
        guard scheduler.needsDraw(fingerprint, visible: visible), gate.acquire() else { return nil }
        var submitted = false
        defer {
            if !submitted {
                gate.release()
                blurCache.invalidate()
            }
        }
        guard let command = queue.makeCommandBuffer() else {
            throw RendererFailure.allocation("command buffer")
        }
        var retained: CVMetalTexture?
        var source = fallback
        if let frame {
            let status = CVMetalTextureCacheCreateTextureFromImage(
                nil, cache, frame.pixelBuffer, nil, .bgra8Unorm, CVPixelBufferGetWidth(frame.pixelBuffer),
                CVPixelBufferGetHeight(frame.pixelBuffer), 0, &retained)
            guard status == kCVReturnSuccess, let retained, let texture = CVMetalTextureGetTexture(retained)
            else { throw RendererFailure.allocation("live CVMetalTexture") }
            source = texture
        }
        let key = BlurCacheKey(
            frameSequence: frame?.sequence ?? 0, generation: frame?.generation ?? 0,
            sourceSize: SIMD2(source.width, source.height),
            quality: min(4096, max(640, blurQuality)))
        let needsBlur = p.angleDegrees < p.workingAngle && p.angleDegrees > 17 && p.blur >= 0.001
        let blurred: MTLTexture = try {
            let trace = PerformanceTrace.signposter.beginInterval("BlurEncode")
            defer { PerformanceTrace.signposter.endInterval("BlurEncode", trace) }
            return needsBlur
                ? try blurCache.encode(source, command: command, key: key)
                : source
        }()
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            throw RendererFailure.encoding
        }
        var uniform = p
        var projection = ProjectionUniforms(p)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentTexture(blurred, index: 1)
        encoder.setFragmentBytes(&uniform, length: MemoryLayout<BendParameters>.stride, index: 0)
        encoder.setFragmentBytes(&projection, length: MemoryLayout<ProjectionUniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        let counters = counters
        if let drawable {
            drawable.addPresentedHandler { presented in counters.presented(at: presented.presentedTime) }
            command.present(drawable)
        }
        let held = (retained, frame)
        let sourceID = frame.map { ObjectIdentifier($0.pixelBuffer) }
        let gate = gate
        let log = log
        let errorHandler = onError
        counters.submitted(source: sourceID)
        let gpuTrace = PerformanceTrace.signposter.beginInterval("GPUDraw")
        command.addCompletedHandler { completed in
            PerformanceTrace.signposter.endInterval("GPUDraw", gpuTrace)
            withExtendedLifetime(held) {}
            counters.completed(
                source: sourceID, milliseconds: (completed.gpuEndTime - completed.gpuStartTime) * 1000)
            gate.release()
            if let error = completed.error {
                log.error("GPU command failed: \(error.localizedDescription,privacy: .public)")
                Task { @MainActor in errorHandler?(error) }
            }
        }
        scheduler.didDraw(fingerprint)
        command.commit()
        submitted = true
        return command
    }
    /// Readback and synchronous waiting are confined to explicitly requested synthetic exports.
    func exportPreview(_ p: BendParameters, to url: URL) throws {
        let w = 960
        let h = 600
        let td = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]
        td.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: td) else {
            throw RendererFailure.allocation("proof texture")
        }
        scheduler.invalidate()
        guard let command = try renderOffscreen(p, to: texture) else { throw RendererFailure.encoding }
        command.waitUntilCompleted()
        if let error = command.error {
            blurCache.invalidate()
            scheduler.invalidate()
            throw error
        }
        guard command.status == .completed else { throw RendererFailure.incompleteCommand }
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        texture.getBytes(&pixels, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
            let cg = CGImage(
                width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(
                    .byteOrder32Little), provider: provider, decode: nil, shouldInterpolate: true,
                intent: .defaultIntent),
            let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
        else { throw RendererFailure.imageRepresentation("PNG") }
        try png.write(to: url, options: .atomic)
    }
    static func previewImage() throws -> CGImage {
        guard
            let context = CGContext(
                data: nil, width: 1280, height: 800, bitsPerComponent: 8, bytesPerRow: 1280 * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw RendererFailure.allocation("preview image") }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        context.setFillColor(red: 0.055, green: 0.105, blue: 0.18, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1280, height: 800))
        for index in 0..<7 {
            let x = CGFloat(index) * 150 - 220
            let path = NSBezierPath()
            path.move(to: NSPoint(x: x, y: 0))
            path.line(to: NSPoint(x: x + 660, y: 800))
            path.line(to: NSPoint(x: x + 870, y: 800))
            path.line(to: NSPoint(x: x + 210, y: 0))
            path.close()
            NSColor(
                red: 0.10 + Double(index) * 0.025, green: 0.28 + Double(index) * 0.042,
                blue: 0.48 + Double(index) * 0.047, alpha: 1
            ).setFill()
            path.fill()
        }
        NSColor.black.withAlphaComponent(0.24).setFill()
        NSBezierPath(roundedRect: NSRect(x: 105, y: 145, width: 420, height: 480), xRadius: 22, yRadius: 22)
            .fill()
        ("FoldUtility" as NSString).draw(
            in: NSRect(x: 140, y: 470, width: 350, height: 80),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 48, weight: .semibold), .foregroundColor: NSColor.white,
            ])
        ("A desktop in motion." as NSString).draw(
            in: NSRect(x: 142, y: 427, width: 350, height: 40),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.white.withAlphaComponent(0.7),
            ])
        for index in 0..<5 {
            NSColor.white.withAlphaComponent(index == 0 ? 0.7 : 0.15).setFill()
            NSBezierPath(
                roundedRect: NSRect(x: 145, y: 340 - index * 36, width: index == 0 ? 270 : 220, height: 9),
                xRadius: 4, yRadius: 4
            ).fill()
        }
        NSColor.white.withAlphaComponent(0.20).setFill()
        NSBezierPath(roundedRect: NSRect(x: 430, y: 24, width: 420, height: 60), xRadius: 15, yRadius: 15)
            .fill()
        for index in 0..<6 {
            NSColor(red: 0.35 + Double(index) * 0.065, green: 0.65, blue: 0.95, alpha: 0.95).setFill()
            NSBezierPath(
                roundedRect: NSRect(x: 458 + index * 62, y: 36, width: 36, height: 36), xRadius: 9, yRadius: 9
            ).fill()
        }
        guard let image = context.makeImage() else { throw RendererFailure.allocation("preview CGImage") }
        return image
    }
}

extension BendParameters {
    var tuning: Tuning {
        var t = Tuning()
        t.perspective = Double(perspective)
        t.stretch = Double(stretch)
        t.blur = Double(blur)
        t.blurStarts = Double(blurStarts)
        t.blurSpread = Double(blurSpread)
        t.shadow = Double(shadow)
        t.workingAngle = Double(workingAngle)
        return t.sanitized()
    }
    func sanitized() -> BendParameters {
        let t = tuning
        var p = self
        p.perspective = Float(t.perspective)
        p.stretch = Float(t.stretch)
        p.blur = Float(t.blur)
        p.blurStarts = Float(t.blurStarts)
        p.blurSpread = Float(t.blurSpread)
        p.shadow = Float(t.shadow)
        p.workingAngle = Float(t.workingAngle)
        p.style = style.isFinite ? min(2, max(0, style)).rounded() : 2
        p.angleDegrees = angleDegrees.isFinite ? min(180, max(0, angleDegrees)) : p.workingAngle
        p.opacity = opacity.isFinite ? min(1, max(0, opacity)) : 1
        if !displayWidthMeters.isFinite || !(0.18...0.5).contains(displayWidthMeters) {
            p.displayWidthMeters = 0.302
        }
        if !displayHeightMeters.isFinite || !(0.1...0.35).contains(displayHeightMeters) {
            p.displayHeightMeters = 0.189
        }
        return p
    }
}

import CoreVideo
import Metal
import XCTest

@testable import FoldUtility

final class RendererTests: XCTestCase {
    func testPresentationMetricsMeasureDisplayCadenceAndIgnoreInvalidTimes() {
        let counters = RenderCounters()
        for time in [0, Double.nan, Double.infinity, -1, 10, 10, 9] {
            counters.presented(at: time)
        }
        for frame in 1...300 { counters.presented(at: 10 + Double(frame) / 120) }
        let metrics = counters.snapshot(blurBuilds: 0, allocations: 0, latest: nil)
        XCTAssertEqual(metrics.presentedFrames, 301)
        XCTAssertEqual(metrics.presentationSeconds, 2.5, accuracy: 0.0001)
        XCTAssertEqual(metrics.presentationIntervalsMilliseconds.count, 240)
        XCTAssertEqual(metrics.presentationIntervalsMilliseconds.last ?? 0, 8.3333, accuracy: 0.001)
    }

    func testBlurPreservesMeanOfFineStripesInsteadOfAliasingBeforeFiltering() throws {
        let width = 3024
        var pixels = [UInt8](repeating: 255, count: width * 256 * 4)
        for y in 0..<256 {
            for x in 0..<width {
                let shade: UInt8 = (x % 4 == 1 || x % 4 == 2) ? 255 : 0
                for c in 0..<3 { pixels[(y * width + x) * 4 + c] = shade }
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        let image = try XCTUnwrap(
            CGImage(
                width: width, height: 256, bitsPerComponent: 8,
                bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
        let renderer = try BendRenderer(frames: FrameStore(), preview: image)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: 960, height: 600, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let target = try XCTUnwrap(renderer.device.makeTexture(descriptor: descriptor))
        var p = BendParameters()
        p.angleDegrees = 60
        p.blur = 1
        p.blurStarts = 0
        p.shadow = 0
        p.style = 0
        try render(renderer, p, target)
        var row = [UInt8](repeating: 0, count: 960 * 4)
        target.getBytes(&row, bytesPerRow: 960 * 4, from: MTLRegionMake2D(0, 260, 960, 1), mipmapLevel: 0)
        let mean = (350..<610).map { Double(row[$0 * 4]) }.reduce(0, +) / 260
        XCTAssertEqual(
            mean, 127.5, accuracy: 8, "Fine stripes should blur to grey, not a sampled solid colour")
    }

    func testFoldedWhiteScreenHasSoftSilhouetteIncludingOutsideItsGeometry() throws {
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: 320, height: 200,
                bitsPerComponent: 8, bytesPerRow: 1280, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 200))
        let renderer = try BendRenderer(frames: FrameStore(), preview: XCTUnwrap(context.makeImage()))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: 320, height: 200, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let target = try XCTUnwrap(renderer.device.makeTexture(descriptor: descriptor))
        var p = BendParameters()
        p.angleDegrees = 60
        p.perspective = 0.5
        p.stretch = 0
        p.blur = 0.8
        p.shadow = 0
        try render(renderer, p, target)
        var row = [UInt8](repeating: 0, count: 1280)
        target.getBytes(&row, bytesPerRow: 1280, from: MTLRegionMake2D(0, 50, 320, 1), mipmapLevel: 0)
        let levels = (0..<320).map { Int(row[$0 * 4]) }
        XCTAssertGreaterThan(levels.max() ?? 0, 200)
        XCTAssertLessThan(levels.min() ?? 255, 10)
        let largestJump = zip(levels, levels.dropFirst()).map { abs($0 - $1) }.max() ?? 0
        XCTAssertLessThan(
            largestJump, 100, "The screen silhouette must fade over multiple pixels, not cut to black")
    }
    func testRecreatedSurfaceDrawsEvenWithUnchangedParameters() throws {
        let (renderer, target, _) = try setup()
        let p = BendParameters()
        try render(renderer, p, target)
        XCTAssertNil(try renderer.renderOffscreen(p, to: target))
        renderer.invalidateSurface()
        try render(renderer, p, target)
        XCTAssertEqual(renderer.metrics.draws, 2)
    }
    func testSameFrameNewAngleDoesNotRebuildBlur() throws {
        let (renderer, target, frames) = try setup()
        frames.activate(generation: 1)
        XCTAssertTrue(frames.accept(try pixel(), generation: 1, timestamp: 1))
        var p = BendParameters()
        p.angleDegrees = 81
        try render(renderer, p, target)
        let before = renderer.metrics
        p.angleDegrees = 80
        try render(renderer, p, target)
        XCTAssertEqual(renderer.metrics.blurBuilds, before.blurBuilds)
        XCTAssertEqual(renderer.metrics.draws, before.draws + 1)
        XCTAssertEqual(renderer.metrics.textureAllocations, before.textureAllocations)
        p.blur = 0.8
        try render(renderer, p, target)
        XCTAssertEqual(
            renderer.metrics.blurBuilds, before.blurBuilds,
            "Blur strength changes LOD, not the cached image pyramid")
        XCTAssertEqual(renderer.metrics.textureAllocations, before.textureAllocations)
    }
    func testNewFrameInvalidatesPyramid() throws {
        let (renderer, target, frames) = try setup()
        frames.activate(generation: 1)
        var p = BendParameters()
        p.angleDegrees = 81
        XCTAssertTrue(frames.accept(try pixel(), generation: 1, timestamp: 1))
        try render(renderer, p, target)
        let before = renderer.metrics.blurBuilds
        XCTAssertTrue(frames.accept(try pixel(), generation: 1, timestamp: 2))
        try render(renderer, p, target)
        XCTAssertEqual(renderer.metrics.blurBuilds, before + 1)
    }
    func testZeroBlurSkipsPassAndHiddenOrIdenticalDrawsSubmitNoGPUWork() throws {
        let (renderer, target, _) = try setup()
        var p = BendParameters()
        p.angleDegrees = 81
        p.blur = 0
        XCTAssertNil(try renderer.renderOffscreen(p, to: target, visible: false))
        XCTAssertEqual(renderer.metrics.draws, 0)
        try render(renderer, p, target)
        XCTAssertEqual(renderer.metrics.blurBuilds, 0)
        XCTAssertNil(try renderer.renderOffscreen(p, to: target))
        XCTAssertEqual(renderer.metrics.draws, 1)
    }
    func testStopReleasesFrameAfterGPUCompletion() throws {
        let (renderer, target, frames) = try setup()
        frames.activate(generation: 1)
        XCTAssertTrue(frames.accept(try pixel(), generation: 1, timestamp: 1))
        var p = BendParameters()
        p.angleDegrees = 81
        let command = try XCTUnwrap(renderer.renderOffscreen(p, to: target))
        frames.clear()
        command.waitUntilCompleted()
        // Metal invokes completion handlers asynchronously; bounded wait observes cleanup.
        let until = Date(timeIntervalSinceNow: 1)
        while renderer.metrics.inFlight > 0 && Date() < until { Thread.sleep(forTimeInterval: 0.001) }
        XCTAssertEqual(renderer.metrics.retainedBuffers, 0)
        XCTAssertEqual(renderer.metrics.inFlight, 0)
    }
    func testAtMostTwoInflightCommandsAndNoAllocationsAfterWarmup() throws {
        let (renderer, target, _) = try setup()
        var p = BendParameters()
        p.angleDegrees = 81
        try render(renderer, p, target)
        let allocated = renderer.metrics.textureAllocations
        for index in 0..<1000 {
            p.angleDegrees = index % 2 == 0 ? 80 : 81
            let command = try XCTUnwrap(renderer.renderOffscreen(p, to: target))
            command.waitUntilCompleted()
            let deadline = Date(timeIntervalSinceNow: 1)
            while renderer.metrics.inFlight > 0 && Date() < deadline { Thread.sleep(forTimeInterval: 0.001) }

        }
        XCTAssertEqual(renderer.metrics.draws, 1001)
        XCTAssertEqual(renderer.metrics.textureAllocations, allocated)
        XCTAssertLessThanOrEqual(renderer.metrics.maximumInFlight, 2)
        XCTAssertEqual(renderer.metrics.blurBuilds, 1)
        let gate = RenderInFlightGate()
        XCTAssertTrue(gate.acquire())
        XCTAssertTrue(gate.acquire())
        XCTAssertFalse(gate.acquire())
        gate.release()
        XCTAssertTrue(gate.acquire())
    }
    func testShaderFadeChangesPixelOpacity() throws {
        let (renderer, target, _) = try setup()
        var p = BendParameters()
        p.blur = 0
        p.opacity = 0.5
        try render(renderer, p, target)
        var pixel = [UInt8](repeating: 0, count: 4)
        target.getBytes(&pixel, bytesPerRow: 4, from: MTLRegionMake2D(48, 30, 1, 1), mipmapLevel: 0)
        XCTAssertEqual(Int(pixel[3]), 128, accuracy: 1)
    }
    func testFiniteExtremeStyleCannotOverflowIntegerConversion() {
        var p = BendParameters()
        p.style = Float.greatestFiniteMagnitude
        XCTAssertEqual(p.sanitized().style, 2)
        p.style = -Float.greatestFiniteMagnitude
        XCTAssertEqual(p.sanitized().style, 0)
    }
    private func setup() throws -> (BendRenderer, MTLTexture, FrameStore) {
        let frames = FrameStore()
        let renderer = try BendRenderer(frames: frames, preview: RenderProof.fixture())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: 96, height: 60, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        return (renderer, try XCTUnwrap(renderer.device.makeTexture(descriptor: descriptor)), frames)
    }
    private func render(_ renderer: BendRenderer, _ p: BendParameters, _ target: MTLTexture) throws {
        let command = try XCTUnwrap(renderer.renderOffscreen(p, to: target))
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)
    }
    private func pixel() throws -> CVPixelBuffer {
        var frame: CVPixelBuffer?
        XCTAssertEqual(
            CVPixelBufferCreate(
                nil, 960, 600, kCVPixelFormatType_32BGRA,
                [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:]]
                    as CFDictionary, &frame), kCVReturnSuccess)
        return try XCTUnwrap(frame)
    }
}

import AppKit
import FoldCore
import Metal
import XCTest

@testable import FoldUtility

final class GeometryShaderTests: XCTestCase {
    func testWorkingAngleFragmentIsPixelIdentity() throws {
        let source = try RenderProof.fixture()
        XCTAssertEqual(source.width, 960)
        XCTAssertEqual(source.height, 600)
        let renderer = try BendRenderer(frames: FrameStore(), preview: source)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(
            "fold-proof-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        var p = BendParameters()
        p.angleDegrees = 95
        p.blur = 0
        p.shadow = 0
        try renderer.exportPreview(p, to: file)
        let rendered = try XCTUnwrap(
            NSImage(contentsOf: file)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        func pixels(_ image: CGImage) throws -> [UInt8] {
            var values = [UInt8](repeating: 0, count: 960 * 600 * 4)
            try values.withUnsafeMutableBytes { bytes in
                let context = try XCTUnwrap(
                    CGContext(
                        data: bytes.baseAddress, width: 960, height: 600, bitsPerComponent: 8,
                        bytesPerRow: 960 * 4, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(image, in: CGRect(x: 0, y: 0, width: 960, height: 600))
            }
            return values
        }
        let a = try pixels(source)
        let b = try pixels(rendered)
        let maximum = zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 0
        XCTAssertLessThanOrEqual(maximum, 1)
    }

    func testGPUProjectionMatchesIndependentCPUForAllProofAngles() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let library = try XCTUnwrap(device.makeDefaultLibrary())
        let pipeline = try device.makeComputePipelineState(
            function: XCTUnwrap(library.makeFunction(name: "foldUVProof")))
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let coordinates = (0...10).flatMap { y in
            (0...10).map { x in SIMD2<Float>(Float(x) / 10, Float(y) / 10) }
        }
        let input = try XCTUnwrap(
            device.makeBuffer(
                bytes: coordinates, length: coordinates.count * MemoryLayout<SIMD2<Float>>.stride))
        let output = try XCTUnwrap(
            device.makeBuffer(length: coordinates.count * MemoryLayout<SIMD2<Float>>.stride))
        for angle: Float in [0, 17, 27, 60, 81, 95, 105, 120] {
            for stretch: Float in [0, 0.25, 1] {
                var p = BendParameters()
                p.angleDegrees = angle
                p.stretch = stretch
                p.perspective = 1
                let command = try XCTUnwrap(queue.makeCommandBuffer())
                let encoder = try XCTUnwrap(command.makeComputeCommandEncoder())
                encoder.setComputePipelineState(pipeline)
                encoder.setBuffer(input, offset: 0, index: 0)
                encoder.setBuffer(output, offset: 0, index: 1)
                encoder.setBytes(&p, length: MemoryLayout<BendParameters>.stride, index: 2)
                var projection = ProjectionUniforms(p)
                encoder.setBytes(&projection, length: MemoryLayout<ProjectionUniforms>.stride, index: 3)
                encoder.dispatchThreads(
                    MTLSize(width: coordinates.count, height: 1, depth: 1),
                    threadsPerThreadgroup: MTLSize(
                        width: min(64, pipeline.maxTotalThreadsPerThreadgroup), height: 1, depth: 1))
                encoder.endEncoding()
                command.commit()
                command.waitUntilCompleted()
                XCTAssertEqual(command.status, .completed)
                let gpu = output.contents().bindMemory(to: SIMD2<Float>.self, capacity: coordinates.count)
                var tuning = Tuning()
                tuning.perspective = 1
                tuning.stretch = Double(stretch)
                for (index, uv) in coordinates.enumerated() {
                    let cpu = FoldGeometry.sourceUV(
                        destinationUV: SIMD2(Double(uv.x), Double(uv.y)), angleDegrees: Double(angle),
                        tuning: tuning,
                        displayMeters: SIMD2(Double(p.displayWidthMeters), Double(p.displayHeightMeters)))
                    if let cpu {
                        XCTAssertEqual(Double(gpu[index].x), cpu.x, accuracy: 1 / 3024.0)
                        XCTAssertEqual(Double(gpu[index].y), cpu.y, accuracy: 1 / 1964.0)
                    } else {
                        XCTAssertEqual(gpu[index], SIMD2<Float>(-1, -1))
                    }
                }
            }
        }
    }
}

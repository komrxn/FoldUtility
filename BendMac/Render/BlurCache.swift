import Metal

struct BlurCacheKey: Equatable {
    let frameSequence: UInt64
    let generation: UInt64
    let sourceSize: SIMD2<Int>
    let quality: Int
}

/// Original pixels supply level zero; a Gaussian mip pyramid starts at level one. Sampling
/// blends neighbouring levels continuously. Rebuilt only when source/size changes,
/// never for angle or blur tuning. All work uses the renderer's sole command queue.
final class BlurCache {
    private let device: MTLDevice
    private let reduction: MTLComputePipelineState
    private var texture: MTLTexture?
    private var levels: [MTLTexture] = []
    private var validKey: BlurCacheKey?
    private(set) var builds = 0
    private(set) var allocations = 0
    init(device: MTLDevice) throws {
        self.device = device
        guard let function = device.makeDefaultLibrary()?.makeFunction(name: "gaussianReduce") else {
            throw RendererFailure.allocation("Gaussian reduction kernel")
        }
        reduction = try device.makeComputePipelineState(function: function)
    }
    func invalidate() { validKey = nil }
    func encode(_ source: MTLTexture, command: MTLCommandBuffer, key: BlurCacheKey) throws -> MTLTexture {
        if key == validKey, let texture { return texture }
        let width = max(1, min(source.width, key.quality) / 2)
        let height = max(1, source.height * width / source.width)
        if texture?.width != width || texture?.height != height || texture?.pixelFormat != source.pixelFormat
        {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: source.pixelFormat, width: width, height: height, mipmapped: true)
            descriptor.usage = [.shaderRead, .shaderWrite, .pixelFormatView]
            descriptor.storageMode = .private
            guard let fresh = device.makeTexture(descriptor: descriptor) else {
                throw RendererFailure.allocation("Gaussian mip texture")
            }
            let views = (0..<fresh.mipmapLevelCount).compactMap {
                fresh.makeTextureView(
                    pixelFormat: fresh.pixelFormat, textureType: .type2D,
                    levels: $0..<($0 + 1), slices: 0..<1)
            }
            guard views.count == fresh.mipmapLevelCount else {
                throw RendererFailure.allocation("Gaussian mip views")
            }
            texture = fresh
            levels = views
            allocations += 1
            validKey = nil
        }
        guard let target = texture else { throw RendererFailure.allocation("Gaussian mip texture") }
        // Keep level zero in the original desktop texture. Fuse Gaussian
        // prefiltering and the first 2× reduction into one pass, avoiding a
        // full Retina copy and a second full-size scratch image.
        guard let encoder = command.makeComputeCommandEncoder() else { throw RendererFailure.encoding }
        encoder.setComputePipelineState(reduction)
        let threadWidth = reduction.threadExecutionWidth
        let group = MTLSize(
            width: threadWidth, height: min(8, reduction.maxTotalThreadsPerThreadgroup / threadWidth),
            depth: 1)
        // One encoder, reusable mip views, explicit inter-level dependency.
        // Avoid separate MPS encoder/scratch setup for each tiny mip level.
        for (index, level) in levels.enumerated() {
            encoder.setTexture(index == 0 ? source : levels[index - 1], index: 0)
            encoder.setTexture(level, index: 1)
            encoder.dispatchThreads(
                MTLSize(width: level.width, height: level.height, depth: 1),
                threadsPerThreadgroup: group)
            if index < levels.count - 1 { encoder.memoryBarrier(scope: .textures) }
        }
        encoder.endEncoding()
        texture = target
        validKey = key
        builds += 1
        return target
    }
}

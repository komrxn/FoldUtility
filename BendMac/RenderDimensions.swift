import CoreGraphics

struct RenderDimensions {
    let meters: SIMD2<Float>
    let approximate: Bool
    static let preview = RenderDimensions(meters: SIMD2(0.302, 0.189), approximate: true)
    static func forDisplay(_ id: CGDirectDisplayID) -> RenderDimensions {
        let size = CGDisplayScreenSize(id)
        if size.width.isFinite, size.height.isFinite, (180...500).contains(size.width),
            (100...350).contains(size.height)
        {
            return RenderDimensions(
                meters: SIMD2(Float(size.width / 1000), Float(size.height / 1000)), approximate: false)
        }
        let model = SystemModel.identifier
        let diagonal: Double
        switch model {
        case "MacBookPro18,1", "MacBookPro18,2": diagonal = 16.2
        case "Mac14,15": diagonal = 15.3
        case "Mac14,2": diagonal = 13.6
        case "MacBookAir10,1", "MacBookPro17,1", "Mac14,7": diagonal = 13.3
        default: diagonal = 14
        }
        let diagonalMeters = diagonal * 0.0254
        let height = diagonalMeters / sqrt(1 + pow(1.6, 2))
        return RenderDimensions(meters: SIMD2(Float(height * 1.6), Float(height)), approximate: true)
    }
}

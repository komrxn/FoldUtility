import AppKit

/// Synthetic-only artifact generation. No desktop pixels or live capture are used.
enum RenderProof {
    static func fixture() throws -> CGImage {
        guard
            let context = CGContext(
                data: nil, width: 960, height: 600, bitsPerComponent: 8, bytesPerRow: 960 * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw NSError(domain: "Proof context", code: 1) }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for row in 0..<10 {
            for column in 0..<16 {
                let grey = (row + column) % 2 == 0 ? 0.2 : 0.82
                context.setFillColor(red: grey, green: grey, blue: grey, alpha: 1)
                context.fill(CGRect(x: column * 60, y: row * 60, width: 60, height: 60))
                ("\(column),\(9-row)" as NSString).draw(
                    at: NSPoint(x: column * 60 + 5, y: row * 60 + 23),
                    withAttributes: [
                        .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .medium),
                        .foregroundColor: NSColor.systemPurple,
                    ])
            }
        }
        context.setFillColor(red: 0.6, green: 0.3, blue: 0.9, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 960, height: 4))
        guard let image = context.makeImage() else { throw NSError(domain: "Proof fixture", code: 1) }
        return image
    }
    static func run(folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let image = try fixture()
        let renderer = try BendRenderer(frames: FrameStore(), preview: image)
        guard let original = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw NSError(domain: "Proof PNG", code: 1) }
        try original.write(to: folder.appendingPathComponent("source.png"), options: .atomic)
        for style in 0...2 {
            for angle in [0, 17, 27, 60, 81, 95, 105, 120] {
                var p = BendParameters()
                p.style = Float(style)
                p.angleDegrees = Float(angle)
                try renderer.exportPreview(
                    p, to: folder.appendingPathComponent("style-\(style)-angle-\(angle).png"))
            }
        }
        renderer.blurQuality = 4096
        var quality = BendParameters()
        quality.angleDegrees = 81
        quality.blur = 0.25
        try renderer.exportPreview(quality, to: folder.appendingPathComponent("blur-quality-native.png"))
        renderer.blurQuality = 1920
        try renderer.exportPreview(quality, to: folder.appendingPathComponent("blur-quality-low-power.png"))
        renderer.blurQuality = 4096
        var identity = BendParameters()
        identity.angleDegrees = 95
        identity.blur = 0
        identity.shadow = 0
        try renderer.exportPreview(identity, to: folder.appendingPathComponent("identity.png"))
        var edge = BendParameters()
        edge.angleDegrees = 81
        edge.blurSpread = 0
        try renderer.exportPreview(edge, to: folder.appendingPathComponent("zero-spread.png"))
    }
}

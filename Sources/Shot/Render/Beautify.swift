import AppKit

struct BackdropPreset: Identifiable, Equatable {
    let id: Int
    let name: String
    let colors: [UInt32]

    static let all: [BackdropPreset] = [
        BackdropPreset(id: 0, name: "Midnight", colors: [0x23252b, 0x0b0b0d]),
        BackdropPreset(id: 1, name: "Aurora", colors: [0x57c1ff, 0x8b6bff]),
        BackdropPreset(id: 2, name: "Sunset", colors: [0xff7a6b, 0xffc533]),
        BackdropPreset(id: 3, name: "Mint", colors: [0x59d499, 0x57c1ff]),
        BackdropPreset(id: 4, name: "Paper", colors: [0xf4f4f6, 0xd5d9e2]),
        BackdropPreset(id: 5, name: "Ink", colors: [0x07080a, 0x07080a]),
    ]
}

/// Optional presentation frame: padding, gradient backdrop, rounded corners and a shadow.
struct BeautifySettings: Equatable {
    var enabled = false
    var preset = 0
    var padding: CGFloat = 56   // points
    var rounded = true

    var cornerRadius: CGFloat { rounded ? 12 : 0 }
    var colors: [NSColor] { BackdropPreset.all[min(preset, BackdropPreset.all.count - 1)].colors.map { NSColor(hex: $0) } }

    static let paddings: [CGFloat] = [32, 56, 96]
}

enum Beautify {
    static func drawBackdrop(_ ctx: CGContext, rect: CGRect, settings: BeautifySettings, radius: CGFloat) {
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.clip()
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let cols = settings.colors.map { $0.cgColor } as CFArray
        if let g = CGGradient(colorsSpace: cs, colors: cols, locations: nil) {
            ctx.drawLinearGradient(g, start: CGPoint(x: rect.minX, y: rect.minY), end: CGPoint(x: rect.maxX, y: rect.maxY), options: [])
        }
        ctx.restoreGState()
    }

    /// Composes the flattened screenshot onto the backdrop. `scale` is pixels per point.
    static func compose(_ image: CGImage, scale: CGFloat, settings: BeautifySettings) -> CGImage {
        guard settings.enabled else { return image }
        let pad = settings.padding * scale
        let w = CGFloat(image.width) + pad * 2, h = CGFloat(image.height) + pad * 2
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)
            ?? CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)
        guard let ctx else { return image }

        // Work top-left, in pixels.
        ctx.translateBy(x: 0, y: h)
        ctx.scaleBy(x: 1, y: -1)
        drawBackdrop(ctx, rect: CGRect(x: 0, y: 0, width: w, height: h), settings: settings, radius: 0)

        let inner = CGRect(x: pad, y: pad, width: CGFloat(image.width), height: CGFloat(image.height))
        let radius = settings.cornerRadius * scale
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -pad * 0.22), blur: pad * 0.5, color: NSColor.black.withAlphaComponent(0.45).cgColor)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.addPath(CGPath(roundedRect: inner, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: inner, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.clip()
        Renderer.drawImage(image, in: inner, ctx)
        ctx.restoreGState()
        return ctx.makeImage() ?? image
    }

    static func downscaled(_ image: CGImage, by scale: CGFloat) -> CGImage {
        guard scale > 1 else { return image }
        let w = Int((CGFloat(image.width) / scale).rounded()), h = Int((CGFloat(image.height) / scale).rounded())
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                                space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }
}

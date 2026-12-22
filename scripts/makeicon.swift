// Generates the Shot app icon: a near-black squircle with viewfinder brackets
// and a red shutter dot. Usage: swift scripts/makeicon.swift <outdir>
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build"
let iconset = "\(out)/AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // macOS icon grid: 824/1024 body centred in the canvas.
    let body = CGRect(x: s * 0.098, y: s * 0.098, width: s * 0.804, height: s * 0.804)
    let radius = body.width * 0.2237
    let squircle = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.45).cgColor)
    NSColor(srgbRed: 0.05, green: 0.05, blue: 0.06, alpha: 1).setFill()
    squircle.fill()
    ctx.restoreGState()

    ctx.saveGState()
    squircle.addClip()
    NSGradient(colors: [NSColor(srgbRed: 0.105, green: 0.11, blue: 0.12, alpha: 1), NSColor(srgbRed: 0.03, green: 0.032, blue: 0.04, alpha: 1)])!
        .draw(in: body, angle: -90)
    // Soft top highlight.
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.10), NSColor.white.withAlphaComponent(0)])!
        .draw(in: CGRect(x: body.minX, y: body.midY, width: body.width, height: body.height / 2), angle: -90)

    // Viewfinder brackets.
    let inset = body.width * 0.22, arm = body.width * 0.17, lw = body.width * 0.046
    let l = body.minX + inset, r = body.maxX - inset, b = body.minY + inset, t = body.maxY - inset
    let p = NSBezierPath()
    p.lineWidth = lw; p.lineCapStyle = .round; p.lineJoinStyle = .round
    for (cx, cy, dx, dy) in [(l, b, 1.0, 1.0), (r, b, -1.0, 1.0), (l, t, 1.0, -1.0), (r, t, -1.0, -1.0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
        p.move(to: NSPoint(x: cx + dx * arm, y: cy)); p.line(to: NSPoint(x: cx, y: cy)); p.line(to: NSPoint(x: cx, y: cy + dy * arm))
    }
    NSColor(white: 0.96, alpha: 1).setStroke()
    p.stroke()

    // Shutter dot with the red launch gradient.
    let d = body.width * 0.20
    let dot = NSBezierPath(ovalIn: CGRect(x: body.midX - d / 2, y: body.midY - d / 2, width: d, height: d))
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.035, color: NSColor(srgbRed: 1, green: 0.34, blue: 0.34, alpha: 0.7).cgColor)
    NSGradient(colors: [NSColor(srgbRed: 1, green: 0.40, blue: 0.40, alpha: 1), NSColor(srgbRed: 0.72, green: 0.10, blue: 0.13, alpha: 1)])!
        .draw(in: dot, angle: -90)
    ctx.restoreGState()
    ctx.restoreGState()

    // Hairline edge.
    NSColor.white.withAlphaComponent(0.12).setStroke()
    squircle.lineWidth = max(1, s * 0.002)
    squircle.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let sizes: [(String, Int)] = [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                              ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)]
for (name, px) in sizes { try render(px).write(to: URL(fileURLWithPath: "\(iconset)/icon_\(name).png")) }
try render(1024).write(to: URL(fileURLWithPath: "\(out)/icon-1024.png"))
print("icon set → \(iconset)")

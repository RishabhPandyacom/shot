import AppKit
import UniformTypeIdentifiers

enum Exporter {
    /// Flattens the base image and every annotation at full pixel resolution.
    static func flatten(base: BaseImages, annotations: [Annotation]) -> CGImage {
        guard !annotations.isEmpty else { return base.original }
        let w = base.original.width, h = base.original.height
        let space = base.original.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)
            ?? CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)
        guard let ctx else { return base.original }

        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: base.scale, y: -base.scale)
        Renderer.drawImage(base.original, in: CGRect(origin: .zero, size: base.size), ctx)
        for a in annotations { Renderer.draw(a, ctx, base: base) }
        return ctx.makeImage() ?? base.original
    }

    static func pngData(_ image: CGImage, scale: CGFloat) -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        return rep.representation(using: .png, properties: [:])
    }

    static func data(_ image: CGImage, scale: CGFloat, type: UTType) -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        if type == .jpeg { return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.92]) }
        return rep.representation(using: .png, properties: [:])
    }
}

enum Clipboard {
    @discardableResult
    static func copy(_ image: CGImage, scale: CGFloat) -> Bool {
        guard let png = Exporter.pngData(image, scale: scale) else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(png, forType: .png)
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        if let tiff = rep.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
        return true
    }
}

import AppKit

/// Draws annotations into a top-left-origin CGContext measured in image points.
/// The same code paints the live canvas and the exported bitmap, so what you
/// see is exactly what lands on the clipboard.
enum Renderer {
    static func drawImage(_ image: CGImage, in rect: CGRect, _ ctx: CGContext) {
        ctx.saveGState()
        ctx.interpolationQuality = .high
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    static func draw(_ a: Annotation, _ ctx: CGContext, base: BaseImages) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        let w = a.lineWidth
        let color = a.color.cg

        switch a.kind {
        case .arrow:
            drawArrow(a, ctx)

        case .line:
            ctx.setShadow(offset: .zero, blur: 4, color: NSColor.black.withAlphaComponent(0.35).cgColor)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(w)
            ctx.setLineCap(.round)
            ctx.move(to: a.p1)
            ctx.addLine(to: a.p2)
            ctx.strokePath()

        case .rect:
            ctx.setShadow(offset: .zero, blur: 4, color: NSColor.black.withAlphaComponent(0.35).cgColor)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(w)
            ctx.setLineJoin(.round)
            let r = a.rect
            let radius = min(6, min(r.width, r.height) / 2)
            let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
            if a.filled {
                ctx.setFillColor(a.color.ns.withAlphaComponent(0.22).cgColor)
                ctx.addPath(path); ctx.fillPath()
            }
            ctx.addPath(path)
            ctx.strokePath()

        case .ellipse:
            ctx.setShadow(offset: .zero, blur: 4, color: NSColor.black.withAlphaComponent(0.35).cgColor)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(w)
            if a.filled {
                ctx.setFillColor(a.color.ns.withAlphaComponent(0.22).cgColor)
                ctx.fillEllipse(in: a.rect)
            }
            ctx.strokeEllipse(in: a.rect)

        case .pen:
            guard a.points.count > 1 else { return }
            ctx.setShadow(offset: .zero, blur: 4, color: NSColor.black.withAlphaComponent(0.35).cgColor)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(w)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addPath(smoothPath(a.points))
            ctx.strokePath()

        case .highlight:
            ctx.setFillColor(a.color.ns.withAlphaComponent(0.38).cgColor)
            ctx.addPath(CGPath(roundedRect: a.rect, cornerWidth: 3, cornerHeight: 3, transform: nil))
            ctx.fillPath()

        case .spotlight:
            let r = a.rect
            guard r.width > 1, r.height > 1 else { return }
            ctx.addRect(CGRect(origin: .zero, size: base.size))
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil))
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.6).cgColor)
            ctx.drawPath(using: .eoFill)

        case .blur, .pixelate:
            let r = a.rect
            guard r.width > 1, r.height > 1 else { return }
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: 4, cornerHeight: 4, transform: nil))
            ctx.clip()
            let layer = a.kind == .blur ? base.blurred : base.pixelated
            drawImage(layer, in: CGRect(origin: .zero, size: base.size), ctx)

        case .text:
            drawText(a, ctx)

        case .step:
            drawStep(a, ctx)

        case .select, .crop:
            break
        }
    }

    // MARK: Arrow

    private static func drawArrow(_ a: Annotation, _ ctx: CGContext) {
        let dx = a.p2.x - a.p1.x, dy = a.p2.y - a.p1.y
        let len = hypot(dx, dy)
        guard len > 2 else { return }
        let ux = dx / len, uy = dy / len
        let nx = -uy, ny = ux
        let w = a.lineWidth

        if a.arrowDouble { drawDoubleArrow(a, ctx, ux: ux, uy: uy, len: len); return }
        let headLen = min(len * 0.7, 10 + w * 3.4)
        let headHalf = headLen * 0.46
        let base = CGPoint(x: a.p2.x - ux * headLen, y: a.p2.y - uy * headLen)

        // Tapered shaft: thin at the tail, full weight at the head.
        let tail = w * 0.28, neck = w * 0.62
        let path = CGMutablePath()
        path.move(to: CGPoint(x: a.p1.x + nx * tail, y: a.p1.y + ny * tail))
        path.addLine(to: CGPoint(x: base.x + nx * neck, y: base.y + ny * neck))
        path.addLine(to: CGPoint(x: base.x + nx * headHalf, y: base.y + ny * headHalf))
        path.addLine(to: a.p2)
        path.addLine(to: CGPoint(x: base.x - nx * headHalf, y: base.y - ny * headHalf))
        path.addLine(to: CGPoint(x: base.x - nx * neck, y: base.y - ny * neck))
        path.addLine(to: CGPoint(x: a.p1.x - nx * tail, y: a.p1.y - ny * tail))
        path.closeSubpath()

        ctx.setShadow(offset: .zero, blur: 4, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setFillColor(a.color.cg)
        ctx.setStrokeColor(a.color.cg)
        ctx.setLineWidth(1.5)
        ctx.setLineJoin(.round)
        ctx.addPath(path)
        ctx.drawPath(using: .fillStroke)
    }

    private static func drawDoubleArrow(_ a: Annotation, _ ctx: CGContext, ux: CGFloat, uy: CGFloat, len: CGFloat) {
        let w = a.lineWidth
        let nx = -uy, ny = ux
        let headLen = min(len * 0.38, 10 + w * 3.4)
        let half = headLen * 0.46
        func head(tip: CGPoint, dir: CGFloat) -> (CGPath, CGPoint) {
            let b = CGPoint(x: tip.x - ux * headLen * dir, y: tip.y - uy * headLen * dir)
            let p = CGMutablePath()
            p.move(to: tip)
            p.addLine(to: CGPoint(x: b.x + nx * half, y: b.y + ny * half))
            p.addLine(to: CGPoint(x: b.x - nx * half, y: b.y - ny * half))
            p.closeSubpath()
            return (p, b)
        }
        let (h2, b2) = head(tip: a.p2, dir: 1)
        let (h1, b1) = head(tip: a.p1, dir: -1)
        ctx.setShadow(offset: .zero, blur: 4, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setStrokeColor(a.color.cg)
        ctx.setFillColor(a.color.cg)
        ctx.setLineWidth(max(1.5, w * 0.9))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.move(to: b1); ctx.addLine(to: b2); ctx.strokePath()
        ctx.addPath(h1); ctx.addPath(h2)
        ctx.drawPath(using: .fillStroke)
    }

    // MARK: Text & steps

    private static func drawText(_ a: Annotation, _ ctx: CGContext) {
        let size = a.textSize
        let r = CGRect(origin: a.p1, size: size)
        let radius = min(8, size.height / 2)
        ctx.setShadow(offset: .zero, blur: 5, color: NSColor.black.withAlphaComponent(0.28).cgColor)
        ctx.setFillColor(a.color.cg)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let textRect = CGRect(
            x: r.minX + Annotation.padX, y: r.minY + Annotation.padY,
            width: size.width - Annotation.padX * 2, height: size.height - Annotation.padY * 2
        )
        (a.text as NSString).draw(
            with: textRect,
            options: [.usesLineFragmentOrigin],
            attributes: [.font: a.font, .foregroundColor: a.color.contrast]
        )
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func drawStep(_ a: Annotation, _ ctx: CGContext) {
        let r = a.stepRadius
        let rect = CGRect(x: a.p1.x - r, y: a.p1.y - r, width: r * 2, height: r * 2)
        ctx.setShadow(offset: .zero, blur: 5, color: NSColor.black.withAlphaComponent(0.3).cgColor)
        ctx.setFillColor(a.color.cg)
        ctx.fillEllipse(in: rect)
        ctx.setShadow(offset: .zero, blur: 0, color: nil)

        let font = NSFont.systemFont(ofSize: r * 1.05, weight: .bold)
        let str = "\(a.number)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: a.color.contrast]
        let sz = str.size(withAttributes: attrs)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        str.draw(at: CGPoint(x: a.p1.x - sz.width / 2, y: a.p1.y - sz.height / 2), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: Helpers

    static func smoothPath(_ pts: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = pts.first else { return path }
        path.move(to: first)
        if pts.count == 2 {
            path.addLine(to: pts[1])
            return path
        }
        for i in 1..<pts.count - 1 {
            let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
            path.addQuadCurve(to: mid, control: pts[i])
        }
        path.addLine(to: pts[pts.count - 1])
        return path
    }
}

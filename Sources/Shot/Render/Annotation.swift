import AppKit

enum ToolKind: String, CaseIterable, Identifiable {
    case select, arrow, line, rect, ellipse, pen, highlight, spotlight, text, step, blur, pixelate, crop

    var id: String { rawValue }

    var key: Character {
        switch self {
        case .select: "v"
        case .arrow: "a"
        case .line: "l"
        case .rect: "r"
        case .ellipse: "o"
        case .pen: "p"
        case .highlight: "h"
        case .spotlight: "s"
        case .text: "t"
        case .step: "n"
        case .blur: "b"
        case .pixelate: "x"
        case .crop: "c"
        }
    }

    var title: String {
        switch self {
        case .select: "Select"
        case .arrow: "Arrow"
        case .line: "Line"
        case .rect: "Rectangle"
        case .ellipse: "Ellipse"
        case .pen: "Pen"
        case .highlight: "Highlight"
        case .spotlight: "Spotlight"
        case .text: "Text"
        case .step: "Step"
        case .blur: "Blur"
        case .pixelate: "Pixelate"
        case .crop: "Crop"
        }
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .rect: "rectangle"
        case .ellipse: "circle"
        case .pen: "scribble"
        case .highlight: "highlighter"
        case .spotlight: "sun.max"
        case .text: "textformat"
        case .step: "1.circle"
        case .blur: "drop"
        case .pixelate: "squareshape.split.3x3"
        case .crop: "crop"
        }
    }

    var isLineLike: Bool { self == .arrow || self == .line }
    var isRectLike: Bool { [.rect, .ellipse, .highlight, .spotlight, .blur, .pixelate].contains(self) }
    /// Filled areas that should not swallow clicks meant for drawing.
    var isArea: Bool { [.highlight, .spotlight, .blur, .pixelate].contains(self) }
    /// Tools whose colour is meaningful.
    var usesColor: Bool { ![.blur, .pixelate, .spotlight, .select, .crop].contains(self) }
    var usesSize: Bool { [.arrow, .line, .rect, .ellipse, .pen, .text, .step].contains(self) }
}

struct RGBA: Hashable {
    var r: CGFloat
    var g: CGFloat
    var b: CGFloat
    var a: CGFloat = 1

    init(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(hex: UInt32, a: CGFloat = 1) {
        self.init(
            r: CGFloat((hex >> 16) & 0xff) / 255,
            g: CGFloat((hex >> 8) & 0xff) / 255,
            b: CGFloat(hex & 0xff) / 255,
            a: a
        )
    }

    var ns: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var cg: CGColor { ns.cgColor }
    var isLight: Bool { 0.299 * r + 0.587 * g + 0.114 * b > 0.62 }
    /// Text colour that stays legible on top of this colour.
    var contrast: NSColor { isLight ? NSColor(hex: 0x18191a) : .white }
}

enum Handle: Hashable {
    case p1, p2
    case topLeft, topRight, bottomLeft, bottomRight
    case top, bottom, left, right
}

struct Annotation: Identifiable, Equatable {
    let id: UUID
    var kind: ToolKind
    var p1: CGPoint
    var p2: CGPoint
    var points: [CGPoint] = []
    var text = ""
    var number = 1
    var color: RGBA
    var lineWidth: CGFloat
    var arrowDouble = false
    var filled = false

    init(kind: ToolKind, at p: CGPoint, color: RGBA, lineWidth: CGFloat) {
        self.id = UUID()
        self.kind = kind
        self.p1 = p
        self.p2 = p
        self.color = color
        self.lineWidth = lineWidth
        if kind == .pen { points = [p] }
    }

    // MARK: Geometry

    var rect: CGRect {
        CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
    }

    var fontSize: CGFloat { 10 + lineWidth * 3 }
    var font: NSFont { .systemFont(ofSize: fontSize, weight: .semibold) }
    var stepRadius: CGFloat { 8 + lineWidth * 2.5 }
    static let padX: CGFloat = 10
    static let padY: CGFloat = 5

    static func measure(_ s: String, font: NSFont) -> CGSize {
        let str = s.isEmpty ? " " : s
        let r = (str as NSString).boundingRect(
            with: CGSize(width: 10_000, height: 10_000),
            options: [.usesLineFragmentOrigin],
            attributes: [.font: font]
        )
        return CGSize(width: ceil(r.width), height: ceil(r.height))
    }

    var textContentSize: CGSize { Annotation.measure(text, font: font) }

    var textSize: CGSize {
        let c = textContentSize
        return CGSize(width: c.width + Annotation.padX * 2, height: c.height + Annotation.padY * 2)
    }

    var bounds: CGRect {
        switch kind {
        case .arrow, .line:
            return rect.insetBy(dx: -(lineWidth + 6), dy: -(lineWidth + 6))
        case .pen:
            guard let first = points.first else { return .zero }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in points {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                .insetBy(dx: -(lineWidth + 4), dy: -(lineWidth + 4))
        case .text:
            return CGRect(origin: p1, size: textSize)
        case .step:
            let r = stepRadius
            return CGRect(x: p1.x - r, y: p1.y - r, width: r * 2, height: r * 2)
        default:
            return rect
        }
    }

    static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        if len2 == 0 { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    func hit(_ p: CGPoint, tolerance t: CGFloat) -> Bool {
        switch kind {
        case .arrow, .line:
            return Annotation.distance(from: p, toSegment: p1, p2) <= max(t, lineWidth / 2 + 3)
        case .pen:
            guard points.count > 1 else { return false }
            for i in 1..<points.count where Annotation.distance(from: p, toSegment: points[i - 1], points[i]) <= max(t, lineWidth / 2 + 3) {
                return true
            }
            return false
        case .rect:
            let r = rect
            return r.insetBy(dx: -t, dy: -t).contains(p) && !r.insetBy(dx: t, dy: t).contains(p)
        case .ellipse:
            let r = rect
            guard r.width > 0, r.height > 0 else { return false }
            let nx = (p.x - r.midX) / (r.width / 2)
            let ny = (p.y - r.midY) / (r.height / 2)
            let d = hypot(nx, ny)
            let tol = t / max(1, min(r.width, r.height) / 2)
            return abs(d - 1) <= tol + 0.02
        case .highlight, .spotlight, .blur, .pixelate:
            return rect.contains(p)
        case .text:
            return bounds.contains(p)
        case .step:
            return hypot(p.x - p1.x, p.y - p1.y) <= stepRadius + t / 2
        default:
            return false
        }
    }

    mutating func translate(by d: CGSize) {
        p1.x += d.width; p1.y += d.height
        p2.x += d.width; p2.y += d.height
        if !points.isEmpty { points = points.map { CGPoint(x: $0.x + d.width, y: $0.y + d.height) } }
    }

    func translated(by d: CGSize) -> Annotation {
        var a = self
        a.translate(by: d)
        return a
    }

    // MARK: Handles

    func handles() -> [(Handle, CGPoint)] {
        if kind.isLineLike { return [(.p1, p1), (.p2, p2)] }
        guard kind.isRectLike else { return [] }
        let r = rect
        return [
            (.topLeft, CGPoint(x: r.minX, y: r.minY)),
            (.topRight, CGPoint(x: r.maxX, y: r.minY)),
            (.bottomLeft, CGPoint(x: r.minX, y: r.maxY)),
            (.bottomRight, CGPoint(x: r.maxX, y: r.maxY)),
            (.top, CGPoint(x: r.midX, y: r.minY)),
            (.bottom, CGPoint(x: r.midX, y: r.maxY)),
            (.left, CGPoint(x: r.minX, y: r.midY)),
            (.right, CGPoint(x: r.maxX, y: r.midY)),
        ]
    }

    mutating func resize(_ h: Handle, to p: CGPoint) {
        switch h {
        case .p1: p1 = p
        case .p2: p2 = p
        default:
            var minX = rect.minX, minY = rect.minY, maxX = rect.maxX, maxY = rect.maxY
            switch h {
            case .topLeft: minX = p.x; minY = p.y
            case .topRight: maxX = p.x; minY = p.y
            case .bottomLeft: minX = p.x; maxY = p.y
            case .bottomRight: maxX = p.x; maxY = p.y
            case .top: minY = p.y
            case .bottom: maxY = p.y
            case .left: minX = p.x
            case .right: maxX = p.x
            default: break
            }
            p1 = CGPoint(x: minX, y: minY)
            p2 = CGPoint(x: maxX, y: maxY)
        }
    }
}

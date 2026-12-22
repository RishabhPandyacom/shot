import AppKit
import Combine

/// The drawing surface. Coordinates inside the model are image points with a
/// top-left origin; this view maps them to a fit-to-window rectangle.
final class CanvasView: NSView, NSTextFieldDelegate {
    let model: EditorModel
    var onCopy: (() -> Void)?
    var onSave: (() -> Void)?
    var onClose: (() -> Void)?

    private var cancellables = Set<AnyCancellable>()
    private(set) var fit: CGFloat = 1
    private(set) var imageRect: CGRect = .zero

    private enum Drag {
        case none
        case create(UUID)
        case move(UUID, CGPoint)
        case resize(UUID, Handle)
        case crop(CGPoint)
    }
    private var drag: Drag = .none
    private var dragMoved = false

    private var editingID: UUID?
    private var editorBox: NSView?
    private var editorField: NSTextField?

    private let topInset: CGFloat = 104
    private let bottomInset: CGFloat = 52
    private let sideInset: CGFloat = 44

    private let backdropView = BackdropView()
    private let imageView = ImageContentView()
    private let annotationView = AnnotationView()
    private var layoutKey = ""

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.canvas.cgColor

        backdropView.canvas = self
        annotationView.canvas = self
        addSubview(backdropView)
        addSubview(imageView)
        addSubview(annotationView)

        model.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.recompute()
                self.annotationView.needsDisplay = true
                self.window?.invalidateCursorRects(for: self)
            }
            .store(in: &cancellables)

        model.$tool
            .removeDuplicates()
            .sink { [weak self] t in
                guard let self else { return }
                if t != .crop { self.model.cropDraft = nil }
                if t == .crop { self.model.selectedID = nil }
            }
            .store(in: &cancellables)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        backdropView.frame = bounds
        annotationView.frame = bounds
        recompute()
        layoutEditor()
    }

    private var pad: CGFloat { model.beautify.enabled ? model.beautify.padding : 0 }

    private func recompute() {
        let size = model.base.size
        let p = pad
        let availW = max(100, bounds.width - sideInset * 2)
        let availH = max(100, bounds.height - topInset - bottomInset)
        fit = min(1, min(availW / (size.width + p * 2), availH / (size.height + p * 2)))
        let w = size.width * fit, h = size.height * fit
        let totalW = w + p * 2 * fit, totalH = h + p * 2 * fit
        imageRect = CGRect(
            x: ((bounds.width - totalW) / 2 + p * fit).rounded(),
            y: (topInset + (availH - totalH) / 2 + p * fit).rounded(),
            width: w, height: h
        )

        let key = "\(imageRect)|\(model.beautify)|\(ObjectIdentifier(model.base).hashValue)"
        if key != layoutKey {
            layoutKey = key
            imageView.frame = imageRect
            imageView.show(model.base.original, cornerRadius: model.beautify.enabled ? model.beautify.cornerRadius * fit : 0)
            backdropView.needsDisplay = true
        }
    }

    private func toImage(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - imageRect.minX) / fit, y: (p.y - imageRect.minY) / fit)
    }

    private func toView(_ p: CGPoint) -> CGPoint {
        CGPoint(x: imageRect.minX + p.x * fit, y: imageRect.minY + p.y * fit)
    }

    private func clamp(_ p: CGPoint) -> CGPoint {
        let s = model.base.size
        return CGPoint(x: max(0, min(s.width, p.x)), y: max(0, min(s.height, p.y)))
    }

    // MARK: Drawing

    /// Static backdrop: shadow + hairline, or the beautify frame. Redrawn only when layout changes.
    func paintBackdrop(_ ctx: CGContext) {
        paintAurora(ctx)
        let b = model.beautify
        if b.enabled {
            let frame = imageRect.insetBy(dx: -b.padding * fit, dy: -b.padding * fit)
            Beautify.drawBackdrop(ctx, rect: frame, settings: b, radius: 0)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -b.padding * fit * 0.22), blur: b.padding * fit * 0.5,
                          color: NSColor.black.withAlphaComponent(0.45).cgColor)
            ctx.setFillColor(NSColor.black.cgColor)
            let r = b.cornerRadius * fit
            ctx.addPath(CGPath(roundedRect: imageRect, cornerWidth: r, cornerHeight: r, transform: nil))
            ctx.fillPath()
            ctx.restoreGState()
        } else {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 32, color: NSColor.black.withAlphaComponent(0.55).cgColor)
            ctx.setFillColor(Theme.surface.cgColor)
            ctx.fill(imageRect)
            ctx.restoreGState()
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.10).cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(imageRect.insetBy(dx: -0.5, dy: -0.5))
        }
    }

    /// A faint blue-to-violet glow behind the toolbar, so the glass has something to refract.
    private func paintAurora(_ ctx: CGContext) {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        func glow(_ center: CGPoint, _ radius: CGFloat, _ color: NSColor) {
            guard let g = CGGradient(colorsSpace: cs, colors: [color.withAlphaComponent(0.20).cgColor, color.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1]) else { return }
            ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
        }
        glow(CGPoint(x: bounds.midX - bounds.width * 0.18, y: 20), bounds.width * 0.42, NSColor(hex: 0x57c1ff))
        glow(CGPoint(x: bounds.midX + bounds.width * 0.2, y: 10), bounds.width * 0.38, NSColor(hex: 0x8b6bff))
    }

    /// Annotations, selection chrome and crop draft. The screenshot itself lives on a cached layer.
    func paintAnnotations(_ ctx: CGContext) {
        let r = model.beautify.enabled ? model.beautify.cornerRadius * fit : 0
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: imageRect, cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.clip()
        ctx.translateBy(x: imageRect.minX, y: imageRect.minY)
        ctx.scaleBy(x: fit, y: fit)
        for a in model.annotations where a.id != editingID {
            Renderer.draw(a, ctx, base: model.base)
        }
        ctx.restoreGState()

        if let sel = model.selected, sel.id != editingID { drawSelection(sel, ctx) }
        if let r = model.cropDraft { drawCrop(r, ctx) }
    }

    private func drawSelection(_ a: Annotation, _ ctx: CGContext) {
        ctx.saveGState()
        let handles = a.handles()
        if handles.isEmpty || !a.kind.isLineLike {
            let b = a.bounds
            let vr = CGRect(origin: toView(b.origin), size: CGSize(width: b.width * fit, height: b.height * fit))
            ctx.setStrokeColor(Theme.accent.withAlphaComponent(0.9).cgColor)
            ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.stroke(vr.insetBy(dx: -2, dy: -2))
            ctx.setLineDash(phase: 0, lengths: [])
        }
        for (_, p) in handles {
            let v = toView(p)
            let r = CGRect(x: v.x - 4.5, y: v.y - 4.5, width: 9, height: 9)
            ctx.setShadow(offset: .zero, blur: 3, color: NSColor.black.withAlphaComponent(0.5).cgColor)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: r)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setStrokeColor(Theme.accent.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: r.insetBy(dx: 0.75, dy: 0.75))
        }
        ctx.restoreGState()
    }

    private func drawCrop(_ r: CGRect, _ ctx: CGContext) {
        let vr = CGRect(origin: toView(r.origin), size: CGSize(width: r.width * fit, height: r.height * fit))
        ctx.saveGState()
        ctx.addRect(imageRect)
        ctx.addRect(vr)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.62).cgColor)
        ctx.drawPath(using: .eoFill)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(vr)
        ctx.restoreGState()

        let label = "\(Int(r.width.rounded())) × \(Int(r.height.rounded()))   ↩ Crop   esc Cancel" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white,
        ]
        let sz = label.size(withAttributes: attrs)
        var o = CGPoint(x: vr.minX, y: vr.maxY + 8)
        if o.y + sz.height + 8 > bounds.height { o.y = vr.minY - sz.height - 16 }
        let pill = CGRect(x: o.x, y: o.y, width: sz.width + 16, height: sz.height + 8)
        ctx.setFillColor(Theme.card.withAlphaComponent(0.95).cgColor)
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.fillPath()
        label.draw(at: CGPoint(x: pill.minX + 8, y: pill.minY + 4), withAttributes: attrs)
    }

    // MARK: Cursor

    override func resetCursorRects() {
        let cursor: NSCursor
        switch model.tool {
        case .select: cursor = .arrow
        case .text: cursor = .iBeam
        default: cursor = .crosshair
        }
        addCursorRect(imageRect, cursor: cursor)
    }

    // MARK: Mouse

    private func hitHandle(of a: Annotation, at p: CGPoint) -> Handle? {
        let r = 9 / fit
        for (h, hp) in a.handles() where hypot(p.x - hp.x, p.y - hp.y) <= r { return h }
        return nil
    }

    private func topAnnotation(at p: CGPoint) -> Annotation? {
        let t = 6 / fit
        // Prefer small, precise shapes over big areas.
        for a in model.annotations.reversed() where !a.kind.isArea && a.hit(p, tolerance: t) { return a }
        for a in model.annotations.reversed() where a.kind.isArea && a.hit(p, tolerance: t) { return a }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        commitEditing()
        let raw = toImage(convert(event.locationInWindow, from: nil))
        let p = clamp(raw)
        dragMoved = false

        if model.tool != .crop, let sel = model.selected {
            if let h = hitHandle(of: sel, at: raw) {
                drag = .resize(sel.id, h)
                return
            }
            if sel.hit(p, tolerance: 6 / fit), !(sel.kind.isArea && model.tool != .select) {
                if model.tool == .text, sel.kind == .text, event.clickCount >= 2 {
                    beginEditing(sel.id)
                    return
                }
                drag = .move(sel.id, p)
                return
            }
        }

        guard imageRect.insetBy(dx: -20, dy: -20).contains(convert(event.locationInWindow, from: nil)) else {
            model.selectedID = nil
            return
        }

        let tool = model.tool
        switch tool {
        case .select:
            if let hit = topAnnotation(at: p) {
                model.selectedID = hit.id
                if hit.kind == .text, event.clickCount >= 2 { beginEditing(hit.id); return }
                drag = .move(hit.id, p)
            } else {
                model.selectedID = nil
            }

        case .text:
            if let hit = topAnnotation(at: p), hit.kind == .text {
                model.selectedID = hit.id
                if event.clickCount >= 2 { beginEditing(hit.id) } else { drag = .move(hit.id, p) }
                return
            }
            var a = Annotation(kind: .text, at: p, color: model.color, lineWidth: model.lineWidth)
            a.p1.y -= a.textSize.height / 2
            model.add(a)
            beginEditing(a.id)

        case .step:
            var a = Annotation(kind: .step, at: p, color: model.color, lineWidth: model.lineWidth)
            a.number = model.nextStepNumber
            model.add(a)
            model.checkpoint()

        case .crop:
            model.cropDraft = CGRect(origin: p, size: .zero)
            drag = .crop(p)

        default:
            let a = Annotation(kind: tool, at: p, color: model.color, lineWidth: model.lineWidth)
            model.add(a)
            drag = .create(a.id)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let raw = toImage(convert(event.locationInWindow, from: nil))
        var p = clamp(raw)
        dragMoved = true
        let shift = event.modifierFlags.contains(.shift)

        switch drag {
        case .none:
            break

        case .create(let id):
            guard let a = model.annotation(id) else { return }
            if a.kind == .pen {
                model.mutate(id) { $0.points.append(p) }
            } else {
                if shift { p = constrain(from: a.p1, to: p, square: a.kind.isRectLike) }
                model.mutate(id) { $0.p2 = p }
            }

        case .move(let id, let last):
            let d = CGSize(width: p.width(from: last), height: p.height(from: last))
            model.mutate(id) { $0.translate(by: d) }
            drag = .move(id, p)

        case .resize(let id, let h):
            guard let a = model.annotation(id) else { return }
            var q = clamp(raw)
            if shift, a.kind.isLineLike {
                let anchor = (h == .p1) ? a.p2 : a.p1
                q = constrain(from: anchor, to: q, square: false)
            }
            model.mutate(id) { $0.resize(h, to: q) }

        case .crop(let start):
            model.cropDraft = CGRect(
                x: min(start.x, p.x), y: min(start.y, p.y),
                width: abs(p.x - start.x), height: abs(p.y - start.y)
            )
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { drag = .none }
        switch drag {
        case .create(let id):
            guard let a = model.annotation(id) else { return }
            let tiny: Bool
            if a.kind == .pen { tiny = a.points.count < 3 }
            else { tiny = hypot(a.p2.x - a.p1.x, a.p2.y - a.p1.y) < 4 }
            if tiny { model.remove(id) } else { model.checkpoint() }

        case .move, .resize:
            if dragMoved { model.checkpoint() }

        case .crop:
            if let r = model.cropDraft, r.width < 6 || r.height < 6 { model.cropDraft = nil }

        case .none:
            break
        }
    }

    private func constrain(from a: CGPoint, to p: CGPoint, square: Bool) -> CGPoint {
        let dx = p.x - a.x, dy = p.y - a.y
        if square {
            let m = max(abs(dx), abs(dy))
            return CGPoint(x: a.x + (dx < 0 ? -m : m), y: a.y + (dy < 0 ? -m : m))
        }
        let angle = atan2(dy, dx)
        let snapped = (angle / (.pi / 4)).rounded() * (.pi / 4)
        let len = hypot(dx, dy)
        return CGPoint(x: a.x + cos(snapped) * len, y: a.y + sin(snapped) * len)
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        if mods.isEmpty, let ch = event.charactersIgnoringModifiers?.lowercased().first,
           let tool = ToolKind.allCases.first(where: { $0.key == ch }) {
            model.tool = tool
            return
        }
        switch event.keyCode {
        case 51, 117: // delete, forward delete
            model.deleteSelected()
        case 36, 76: // return
            if model.cropDraft != nil { model.applyCrop() }
        case 53: // escape
            if model.cropDraft != nil { model.cropDraft = nil }
            else if model.selectedID != nil { model.selectedID = nil }
            else { onClose?() }
        case 123, 124, 125, 126:
            nudge(event)
        default:
            super.keyDown(with: event)
        }
    }

    private func nudge(_ event: NSEvent) {
        guard let id = model.selectedID else { return }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        var d = CGSize.zero
        switch event.keyCode {
        case 123: d.width = -step
        case 124: d.width = step
        case 125: d.height = step
        default: d.height = -step
        }
        model.mutate(id) { $0.translate(by: d) }
        model.checkpoint()
    }

    // MARK: Menu actions (reached through the responder chain)

    @objc func undo(_ sender: Any?) { commitEditing(); model.undo() }
    @objc func redo(_ sender: Any?) { commitEditing(); model.redo() }
    @objc func copy(_ sender: Any?) { onCopy?() }
    @objc func saveDocument(_ sender: Any?) { onSave?() }
    @objc func delete(_ sender: Any?) { model.deleteSelected() }
    @objc override func selectAll(_ sender: Any?) {}

    // MARK: Text editing

    func beginEditing(_ id: UUID) {
        guard let a = model.annotation(id) else { return }
        editingID = id
        model.selectedID = id

        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = a.color.cg
        box.layer?.shadowColor = NSColor.black.cgColor
        box.layer?.shadowOpacity = 0.28
        box.layer?.shadowRadius = 5
        box.layer?.shadowOffset = .zero

        let field = NSTextField(string: a.text)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.textColor = a.color.contrast
        field.insertionPointColorIfAvailable(a.color.contrast)
        field.delegate = self
        field.lineBreakMode = .byClipping
        field.maximumNumberOfLines = 0
        field.cell?.isScrollable = false
        field.cell?.wraps = false

        box.addSubview(field)
        addSubview(box)
        editorBox = box
        editorField = field
        layoutEditor()
        window?.makeFirstResponder(field)
        annotationView.needsDisplay = true
    }

    private func layoutEditor() {
        guard let id = editingID, let a = model.annotation(id), let box = editorBox, let field = editorField else { return }
        let size = a.textSize
        let origin = toView(a.p1)
        box.frame = CGRect(origin: origin, size: CGSize(width: size.width * fit, height: size.height * fit))
        box.layer?.cornerRadius = min(8, size.height / 2) * fit
        field.font = NSFont.systemFont(ofSize: a.fontSize * fit, weight: .semibold)
        let c = a.textContentSize
        field.frame = CGRect(
            x: Annotation.padX * fit - 2, y: Annotation.padY * fit,
            width: c.width * fit + 8, height: c.height * fit
        )
    }

    #if DEBUG
    func debugType(_ text: String) {
        editorField?.stringValue = text
        guard let id = editingID else { return }
        model.mutate(id) { $0.text = text }
        layoutEditor()
    }
    func debugSync() { recompute(); annotationView.needsDisplay = true; backdropView.needsDisplay = true }
    func debugImagePoint(_ p: CGPoint) -> NSPoint { convert(toView(p), to: nil) }
    #endif

    func controlTextDidChange(_ obj: Notification) {
        guard let id = editingID, let field = editorField else { return }
        model.mutate(id) { $0.text = field.stringValue }
        layoutEditor()
    }

    func controlTextDidEndEditing(_ obj: Notification) { commitEditing() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.insertNewline(_:)) {
            if NSEvent.modifierFlags.contains(.shift) {
                textView.insertNewlineIgnoringFieldEditor(nil)
            } else {
                commitEditing()
            }
            return true
        }
        if sel == #selector(NSResponder.cancelOperation(_:)) {
            commitEditing()
            return true
        }
        return false
    }

    func commitEditing() {
        guard let id = editingID else { return }
        editingID = nil
        let text = (editorField?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        editorBox?.removeFromSuperview()
        editorBox = nil
        editorField = nil
        if text.isEmpty {
            model.remove(id)
        } else {
            model.mutate(id) { $0.text = text }
        }
        model.checkpoint()
        window?.makeFirstResponder(self)
        annotationView.needsDisplay = true
    }
}

private extension CGPoint {
    func width(from o: CGPoint) -> CGFloat { x - o.x }
    func height(from o: CGPoint) -> CGFloat { y - o.y }
}

private extension NSTextField {
    func insertionPointColorIfAvailable(_ color: NSColor) {
        (currentEditor() as? NSTextView)?.insertionPointColor = color
    }
}


// MARK: - Layered subviews

private class PassThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Draws the shadow / beautify frame behind the screenshot.
private final class BackdropView: PassThroughView {
    weak var canvas: CanvasView?
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        canvas?.paintBackdrop(ctx)
    }
}

/// Holds the screenshot as a layer's contents, so dragging an annotation never re-renders the pixels.
private final class ImageContentView: PassThroughView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.contentsGravity = .resize
        layer?.magnificationFilter = .linear
        layer?.minificationFilter = .trilinear
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { false }

    func show(_ image: CGImage, cornerRadius: CGFloat) {
        layer?.contents = image
        layer?.cornerRadius = cornerRadius
    }
}

/// Transparent overlay for annotations and selection chrome.
private final class AnnotationView: PassThroughView {
    weak var canvas: CanvasView?
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        canvas?.paintAnnotations(ctx)
    }
}

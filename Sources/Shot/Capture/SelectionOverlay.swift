import AppKit

struct SelectionResult {
    let shot: ScreenImage
    /// Selection in the screen's local point space, top-left origin.
    let rect: CGRect

    var cropped: CGImage? { SelectionResult.crop(shot, rect) }

    static func crop(_ shot: ScreenImage, _ rect: CGRect) -> CGImage? {
        let s = shot.scale
        let px = CGRect(x: (rect.minX * s).rounded(), y: (rect.minY * s).rounded(),
                        width: (rect.width * s).rounded(), height: (rect.height * s).rounded())
            .intersection(CGRect(x: 0, y: 0, width: shot.image.width, height: shot.image.height))
        guard px.width >= 1, px.height >= 1 else { return nil }
        return shot.image.cropping(to: px)
    }

    /// Selection in global CoreGraphics space (for "repeat last region").
    var globalRect: CGRect { rect.offsetBy(dx: shot.screen.cgFrame.minX, dy: shot.screen.cgFrame.minY) }
}

enum OverlayMode { case region, text }

/// Freezes every screen under a dim layer and lets the user drag a region, or
/// click a window. Capturing first and cropping afterwards means the result is
/// exactly what was on screen when the shortcut fired.
final class SelectionOverlay {
    private var windows: [OverlayWindow] = []
    private var observers: [NSObjectProtocol] = []
    private var completion: ((SelectionResult?) -> Void)?
    private let allWindows = ScreenGrabber.visibleWindows()

    func present(shots: [ScreenImage], mode: OverlayMode, completion: @escaping (SelectionResult?) -> Void) {
        self.completion = completion
        let mouse = NSEvent.mouseLocation
        for shot in shots {
            windows.append(OverlayWindow(shot: shot, windows: allWindows, mode: mode) { [weak self] result in self?.finish(result) })
        }
        NSApp.activate(ignoringOtherApps: true)
        for w in windows { w.orderFrontRegardless() }
        let key = windows.first { $0.frame.contains(mouse) } ?? windows.first
        key?.makeKeyAndOrderFront(nil)
        key?.makeFirstResponder(key?.contentView)
        NSCursor.crosshair.set()
        // Show the loupe immediately, without waiting for the first mouse move.
        for w in windows where w.frame.contains(mouse) { w.seed(mouse: mouse) }
        // If anything steals activation while the overlay is up, take it straight back.
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.completion != nil else { return }
            NSApp.activate(ignoringOtherApps: true)
            let mouse = NSEvent.mouseLocation
            let key = self.windows.first { $0.frame.contains(mouse) } ?? self.windows.first
            key?.makeKeyAndOrderFront(nil)
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
            let app = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.localizedName ?? "?"
        })
        // An inactive app's cursor only updates on the next mouse move; nudge it so the
        // crosshair is there from the first frame, not after a click.
        for delay in [0.0, 0.04, 0.12, 0.3] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.completion != nil else { return }
                for w in self.windows { w.invalidateCursorRects(for: w.contentView!) }
                NSCursor.crosshair.set()
                if let p = CGEvent(source: nil)?.location { CGWarpMouseCursorPosition(p) }
                CGAssociateMouseAndMouseCursorPosition(1)
            }
        }
    }

    /// The completion runs *before* the overlay goes away, so the app never
    /// loses focus between the overlay closing and the editor opening.
    private func finish(_ result: SelectionResult?) {
        guard let completion else { return }
        self.completion = nil
        completion(result)
        for w in windows { w.orderOut(nil) }
        windows.removeAll()
        for o in observers { NotificationCenter.default.removeObserver(o); NSWorkspace.shared.notificationCenter.removeObserver(o) }
        observers.removeAll()
    }
}

/// A non-activating panel: it takes the very first click and key events without
/// waiting for the app to become active, so the first drag always counts.
private final class OverlayWindow: NSPanel {
    init(shot: ScreenImage, windows: [WindowInfo], mode: OverlayMode, done: @escaping (SelectionResult?) -> Void) {
        super.init(contentRect: shot.screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let view = OverlayView(shot: shot, windows: windows, mode: mode, done: done)
        view.frame = CGRect(origin: .zero, size: shot.screen.frame.size)
        contentView = view
        setFrame(shot.screen.frame, display: false)
    }

    func seed(mouse: CGPoint) {
        (contentView as? OverlayView)?.seed(CGPoint(x: mouse.x - frame.minX, y: frame.maxY - mouse.y))
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// MARK: - Loupe

/// A pixel magnifier with grid and colour readout, so selections can be exact.
private final class LoupeView: NSView {
    private let image: CGImage
    private let scale: CGFloat
    private var center = CGPoint.zero
    private let cells = 13
    private let side: CGFloat = 130
    private var hex = "#000000"

    init(image: CGImage, scale: CGFloat) {
        self.image = image
        self.scale = scale
        super.init(frame: CGRect(x: 0, y: 0, width: 130, height: 130 + 26))
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    func update(at p: CGPoint, in bounds: CGRect) {
        center = p
        var o = CGPoint(x: p.x + 22, y: p.y + 22)
        if o.x + frame.width > bounds.width - 6 { o.x = p.x - 22 - frame.width }
        if o.y + frame.height > bounds.height - 6 { o.y = p.y - 22 - frame.height }
        frame.origin = o
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let px = Int((center.x * scale).rounded(.down)), py = Int((center.y * scale).rounded(.down))
        let half = cells / 2

        // Sample a cells×cells block (black outside the image) into a tiny bitmap.
        var data = [UInt8](repeating: 0, count: cells * cells * 4)
        let small = CGContext(data: &data, width: cells, height: cells, bitsPerComponent: 8, bytesPerRow: cells * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        small.interpolationQuality = .none
        small.draw(image, in: CGRect(x: -(px - half), y: -(image.height - py - half - 1), width: image.width, height: image.height))
        let c = (half * cells + half) * 4
        hex = String(format: "#%02X%02X%02X", data[c], data[c + 1], data[c + 2])

        let circle = CGRect(x: 0, y: 0, width: side, height: side)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 4), blur: 14, color: NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.setFillColor(Theme.surface.cgColor)
        ctx.fillEllipse(in: circle)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addEllipse(in: circle.insetBy(dx: 2, dy: 2))
        ctx.clip()
        ctx.interpolationQuality = .none
        if let tiny = small.makeImage() {
            ctx.translateBy(x: 0, y: side)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(tiny, in: circle)
        }
        ctx.restoreGState()

        // Pixel grid.
        ctx.saveGState()
        ctx.addEllipse(in: circle.insetBy(dx: 2, dy: 2))
        ctx.clip()
        let cell = side / CGFloat(cells)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.16).cgColor)
        ctx.setLineWidth(0.5)
        for i in 0...cells {
            let v = CGFloat(i) * cell
            ctx.move(to: CGPoint(x: v, y: 0)); ctx.addLine(to: CGPoint(x: v, y: side))
            ctx.move(to: CGPoint(x: 0, y: v)); ctx.addLine(to: CGPoint(x: side, y: v))
        }
        ctx.strokePath()
        let centerCell = CGRect(x: CGFloat(half) * cell, y: CGFloat(half) * cell, width: cell, height: cell)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(centerCell)
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineWidth(0.75)
        ctx.stroke(centerCell.insetBy(dx: -1, dy: -1))
        ctx.restoreGState()

        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.28).cgColor)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: circle.insetBy(dx: 0.5, dy: 0.5))

        // Readout.
        let text = "\(Int(center.x.rounded(.down))), \(Int(center.y.rounded(.down)))   \(hex)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: Theme.ink,
        ]
        let sz = text.size(withAttributes: attrs)
        let pill = CGRect(x: (side - sz.width - 16) / 2, y: side + 4, width: sz.width + 16, height: 20)
        ctx.setFillColor(Theme.surface.withAlphaComponent(0.96).cgColor)
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.fillPath()
        ctx.setStrokeColor(Theme.hairline.cgColor)
        ctx.addPath(CGPath(roundedRect: pill.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.strokePath()
        text.draw(at: CGPoint(x: pill.minX + 8, y: pill.minY + (20 - sz.height) / 2), withAttributes: attrs)
    }
}

// MARK: - Overlay view

private final class OverlayView: NSView {
    private let shot: ScreenImage
    private let windows: [CGRect] // screen-local, front-to-back
    private let mode: OverlayMode
    private let done: (SelectionResult?) -> Void

    private let dim = CAShapeLayer()
    private let border = CAShapeLayer()
    private let imageLayer = CALayer()
    private let label = NSVisualEffectView()
    private let labelText = NSTextField(labelWithString: "")
    private let hint = NSVisualEffectView()
    private let hintText = NSTextField(labelWithString: "")
    private let loupe: LoupeView

    private var start: CGPoint?
    private var last: CGPoint?
    private var dragging = false
    private var spaceHeld = false
    private var selection: CGRect? { didSet { updateLayers() } }

    init(shot: ScreenImage, windows: [WindowInfo], mode: OverlayMode, done: @escaping (SelectionResult?) -> Void) {
        self.shot = shot
        self.mode = mode
        self.done = done
        self.loupe = LoupeView(image: shot.image, scale: shot.scale)
        let origin = shot.screen.cgFrame.origin
        self.windows = !Prefs.shared.snapToWindows ? [] : windows
            .map { $0.frame.offsetBy(dx: -origin.x, dy: -origin.y) }
            .map { $0.intersection(CGRect(origin: .zero, size: shot.screen.frame.size)) }
            // Skip maximised windows: clicking on one should never grab the whole screen.
            .filter { r in
                let screen = shot.screen.frame.size
                return !r.isNull && r.width > 40 && r.height > 30 && r.width * r.height < screen.width * screen.height * 0.85
            }
        super.init(frame: .zero)
        wantsLayer = true

        imageLayer.contents = shot.image
        imageLayer.contentsGravity = .resize
        imageLayer.magnificationFilter = .linear
        layer?.addSublayer(imageLayer)

        dim.fillColor = NSColor.black.withAlphaComponent(0.42).cgColor
        dim.fillRule = .evenOdd
        layer?.addSublayer(dim)

        border.fillColor = nil
        border.strokeColor = NSColor.white.cgColor
        border.lineWidth = 1
        layer?.addSublayer(border)

        style(label, text: labelText, radius: 7)
        label.isHidden = true
        addSubview(label)

        style(hint, text: hintText, radius: 10)
        hintText.font = .systemFont(ofSize: 12.5, weight: .medium)
        hintText.stringValue = mode == .text
            ? "Drag over the text to copy it  ·  esc to cancel"
            : (Prefs.shared.snapToWindows ? "Drag a region or click a window  ·  hold space to move  ·  esc to cancel" : "Drag a region  ·  hold space to move  ·  esc to cancel")
        hintText.sizeToFit()
        hint.frame.size = CGSize(width: hintText.frame.width + 28, height: 30)
        hintText.frame.origin = CGPoint(x: 14, y: (30 - hintText.frame.height) / 2)
        addSubview(hint)

        loupe.isHidden = true
        addSubview(loupe)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func style(_ v: NSVisualEffectView, text: NSTextField, radius: CGFloat) {
        v.material = .hudWindow
        v.blendingMode = .withinWindow
        v.state = .active
        v.appearance = NSAppearance(named: .darkAqua)
        v.wantsLayer = true
        v.layer?.cornerRadius = radius
        v.layer?.borderWidth = 1
        v.layer?.borderColor = NSColor(hex: 0x242728).cgColor
        text.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        text.textColor = Theme.ink
        v.addSubview(text)
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        dim.frame = bounds
        border.frame = bounds
        CATransaction.commit()
        hint.frame.origin = CGPoint(x: (bounds.width - hint.frame.width) / 2, y: 46)
        updateLayers()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect, .cursorUpdate],
                                       owner: self, userInfo: nil))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseExited(with event: NSEvent) { loupe.isHidden = true }

    private func updateLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let full = CGMutablePath()
        full.addRect(bounds)
        if let r = selection {
            full.addRect(r)
            border.path = CGPath(rect: r.insetBy(dx: 0.5, dy: 0.5), transform: nil)
            border.isHidden = false
            label.isHidden = false
            labelText.stringValue = "\(Int(r.width.rounded())) × \(Int(r.height.rounded()))"
            labelText.sizeToFit()
            let size = CGSize(width: labelText.frame.width + 16, height: 22)
            labelText.frame.origin = CGPoint(x: 8, y: (size.height - labelText.frame.height) / 2)
            var o = CGPoint(x: r.minX, y: r.minY - size.height - 8)
            if o.y < 4 { o.y = r.minY + 8 }
            if o.x + size.width > bounds.width - 4 { o.x = bounds.width - size.width - 4 }
            label.frame = CGRect(origin: o, size: size)
        } else {
            border.isHidden = true
            label.isHidden = true
        }
        dim.path = full
        CATransaction.commit()
    }

    private func local(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    private func windowRect(at p: CGPoint) -> CGRect? { windows.first { $0.contains(p) } }

    private func moveLoupe(_ p: CGPoint) {
        guard Prefs.shared.showLoupe else { return }
        loupe.isHidden = false
        loupe.update(at: p, in: bounds)
    }

    func seed(_ p: CGPoint) {
        moveLoupe(p)
        selection = mode == .region ? windowRect(at: p) : nil
    }

    override func mouseMoved(with event: NSEvent) {
        let p = local(event)
        moveLoupe(p)
        guard !dragging else { return }
        selection = mode == .region ? windowRect(at: p) : nil
    }

    override func mouseDown(with event: NSEvent) {
        start = local(event)
        last = start
        dragging = false
        hint.animator().alphaValue = 0
    }

    override func mouseDragged(with event: NSEvent) {
        let p = local(event)
        if start == nil { start = p; last = p; hint.animator().alphaValue = 0 }
        guard var s = start else { return }
        moveLoupe(p)
        if !dragging, hypot(p.x - s.x, p.y - s.y) > 3 { dragging = true }
        if spaceHeld, let l = last {
            // Space: slide the whole selection instead of resizing it.
            s.x += p.x - l.x
            s.y += p.y - l.y
            start = s
        }
        last = p
        guard dragging else { return }
        var r: CGRect
        if event.modifierFlags.contains(.option) {
            let dx = abs(p.x - s.x), dy = abs(p.y - s.y)
            r = CGRect(x: s.x - dx, y: s.y - dy, width: dx * 2, height: dy * 2)
        } else {
            r = CGRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(p.x - s.x), height: abs(p.y - s.y))
        }
        if event.modifierFlags.contains(.shift) {
            let m = max(r.width, r.height)
            r.size = CGSize(width: m, height: m)
        }
        selection = r.intersection(bounds)
    }

    override func mouseUp(with event: NSEvent) {
        defer { start = nil; dragging = false }
        if dragging, let r = selection, r.width >= 4, r.height >= 4 {
            done(SelectionResult(shot: shot, rect: r))
        } else if !dragging, mode == .region, let r = windowRect(at: local(event)) {
            done(SelectionResult(shot: shot, rect: r))
        } else {
            done(nil)
        }
    }

    override func rightMouseDown(with event: NSEvent) { done(nil) }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: done(nil)
        case 49: spaceHeld = true
        default: super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { spaceHeld = false } else { super.keyUp(with: event) }
    }
}

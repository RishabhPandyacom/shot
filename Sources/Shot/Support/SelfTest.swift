#if DEBUG
import AppKit

/// Drives the real canvas with synthetic mouse events and checks the results.
/// Run with: .build/debug/Shot --selftest <outdir>
enum SelfTest {
    static var failures = 0

    static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        print("\(ok ? "PASS" : "FAIL")  \(name) \(detail)")
        if !ok { failures += 1 }
    }

    static func mouse(_ type: NSEvent.EventType, _ p: NSPoint, _ w: NSWindow, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: p, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    static func drag(_ c: CanvasView, from a: CGPoint, to b: CGPoint, flags: NSEvent.ModifierFlags = []) {
        let w = c.window!
        c.mouseDown(with: mouse(.leftMouseDown, c.debugImagePoint(a), w, flags: flags))
        for i in 1...6 {
            let t = CGFloat(i) / 6
            let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            c.mouseDragged(with: mouse(.leftMouseDragged, c.debugImagePoint(p), w, flags: flags))
        }
        c.mouseUp(with: mouse(.leftMouseUp, c.debugImagePoint(b), w, flags: flags))
    }

    static func click(_ c: CanvasView, at p: CGPoint, clicks: Int = 1) {
        let w = c.window!
        c.mouseDown(with: mouse(.leftMouseDown, c.debugImagePoint(p), w, clicks: clicks))
        c.mouseUp(with: mouse(.leftMouseUp, c.debugImagePoint(p), w, clicks: clicks))
    }

    static func snapshot(_ w: NSWindow, to path: String) {
        (w.contentView?.subviews.first { $0 is CanvasView } as? CanvasView)?.debugSync()
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        w.contentView?.layoutSubtreeIfNeeded()
        guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    static func region(_ image: CGImage, _ r: CGRect, scale: CGFloat) -> [UInt8] {
        let px = CGRect(x: r.minX * scale, y: r.minY * scale, width: r.width * scale, height: r.height * scale)
        guard let c = image.cropping(to: px) else { return [] }
        let w = c.width, h = c.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(c, in: CGRect(x: 0, y: 0, width: w, height: h))
        return data
    }

    /// Exercises the real capture path (needs Screen Recording permission). Prints statistics only.
    static func capture() {
        print("preflight screen access:", CGPreflightScreenCaptureAccess())
        Task { @MainActor in
            do {
                let t0 = Date()
                let shots = try await ScreenGrabber.grabAll()
                print("grabAll: \(shots.count) screen(s) in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
                for s in shots {
                    let img = s.image
                    print("  \(Int(s.screen.frame.width))x\(Int(s.screen.frame.height)) pt  scale \(s.scale)  image \(img.width)x\(img.height)")
                    // Crop a 200x120 pt region exactly as the overlay would.
                    let r = SelectionResult(shot: s, rect: CGRect(x: 100, y: 100, width: 200, height: 120))
                    if let c = r.cropped {
                        let px = region(img, CGRect(x: 0, y: 0, width: s.screen.frame.width, height: s.screen.frame.height), scale: s.scale)
                        var colors = Set<UInt32>()
                        for i in stride(from: 0, to: px.count, by: 4 * 7) { colors.insert(UInt32(px[i]) << 16 | UInt32(px[i+1]) << 8 | UInt32(px[i+2])) }
                        check("crop is \(Int(200 * s.scale))x\(Int(120 * s.scale)) px", c.width == Int(200 * s.scale) && c.height == Int(120 * s.scale))
                        check("capture has real content", colors.count > 50, "(\(colors.count) distinct colours)")
                    } else { check("crop produced an image", false) }
                }
                let windows = ScreenGrabber.visibleWindows()
                check("window list populated", !windows.isEmpty, "(\(windows.count) windows)")
                check("hotkey ⌘F13 registers", HotKeyCenter.shared.register(keyCode: 105, modifiers: 0, handler: {}))
            } catch {
                print("FAIL  capture threw: \(error)")
                failures += 1
            }
            print(failures == 0 ? "\nCAPTURE OK" : "\n\(failures) FAILED")
            exit(failures == 0 ? 0 : 1)
        }
    }

    /// Pure-logic checks: geometry, history, crop, framing. No window needed.
    static func unit() {
        func ann(_ k: ToolKind, _ a: CGPoint, _ b: CGPoint) -> Annotation {
            var x = Annotation(kind: k, at: a, color: Theme.palette[0], lineWidth: 4); x.p2 = b; return x
        }
        func model() -> EditorModel {
            let ctx = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            return EditorModel(base: BaseImages(ctx.makeImage()!, scale: 2))
        }
        check("unit: rect normalises reversed drag", ann(.rect, CGPoint(x: 100, y: 80), CGPoint(x: 20, y: 10)).rect == CGRect(x: 20, y: 10, width: 80, height: 70))
        let arrow = ann(.arrow, .zero, CGPoint(x: 100, y: 0))
        check("unit: arrow hit near line only", arrow.hit(CGPoint(x: 50, y: 4), tolerance: 6) && !arrow.hit(CGPoint(x: 50, y: 30), tolerance: 6))
        let outline = ann(.rect, .zero, CGPoint(x: 100, y: 100))
        check("unit: outline rect ignores interior", outline.hit(CGPoint(x: 0, y: 50), tolerance: 6) && !outline.hit(CGPoint(x: 50, y: 50), tolerance: 6))
        var r = ann(.rect, CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 60))
        r.resize(.bottomRight, to: CGPoint(x: 90, y: 40))
        check("unit: corner resize keeps opposite corner", r.rect == CGRect(x: 10, y: 10, width: 80, height: 30))
        var pen = Annotation(kind: .pen, at: CGPoint(x: 1, y: 1), color: Theme.palette[0], lineWidth: 2)
        pen.points.append(CGPoint(x: 5, y: 5))
        pen.translate(by: CGSize(width: 10, height: -1))
        check("unit: translate moves pen points", pen.points.last == CGPoint(x: 15, y: 4))
        check("unit: default shortcut glyphs", Shortcut.defaults[.region]?.glyphs == "⌘4")

        let m = model()
        m.add(Annotation(kind: .step, at: CGPoint(x: 5, y: 5), color: Theme.palette[0], lineWidth: 4))
        m.checkpoint(); m.undo()
        check("unit: undo empties", m.annotations.isEmpty && m.canRedo)
        m.redo()
        check("unit: redo restores", m.annotations.count == 1)

        let c = model()
        c.add(Annotation(kind: .step, at: CGPoint(x: 10, y: 8), color: Theme.palette[0], lineWidth: 4))
        c.cropDraft = CGRect(x: 4, y: 2, width: 10, height: 8)
        c.applyCrop()
        check("unit: crop resizes and shifts annotations", c.base.size == CGSize(width: 10, height: 8) && c.annotations[0].p1 == CGPoint(x: 6, y: 6))

        let b = model()
        b.beautify.enabled = true
        check("unit: beautify pads", b.output(downscale: false).image.width == 40 + Int(b.beautify.padding * 2 * 2))
        check("unit: downscale halves", model().output(downscale: true).image.width == 20)
    }

    static func run(editor: EditorWindowController, outDir: String) {
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        unit()
        let m = editor.model, c = editor.canvas, w = editor.window!
        w.makeKeyAndOrderFront(nil)
        c.layoutSubtreeIfNeeded()
        let original = m.base.original
        let scale = m.base.scale
        check("starts clean", m.annotations.isEmpty && !m.canUndo)

        // Arrow
        m.tool = .arrow
        drag(c, from: CGPoint(x: 345, y: 388), to: CGPoint(x: 242, y: 336))
        check("arrow created", m.annotations.count == 1 && m.annotations[0].kind == .arrow)
        check("arrow committed to history", m.canUndo)

        // Rectangle + shift-constrain
        m.setColor(Theme.palette[3])
        m.tool = .rect
        drag(c, from: CGPoint(x: 62, y: 82), to: CGPoint(x: 252, y: 120))
        check("rect created", m.annotations.count == 2)

        // Tiny drag is discarded
        drag(c, from: CGPoint(x: 400, y: 100), to: CGPoint(x: 401, y: 101))
        check("tiny drag discarded", m.annotations.count == 2)

        // Blur over the email address changes pixels; original untouched
        m.tool = .blur
        let blurRect = CGRect(x: 172, y: 166, width: 150, height: 24)
        drag(c, from: blurRect.origin, to: CGPoint(x: blurRect.maxX, y: blurRect.maxY))
        check("blur created", m.annotations.count == 3 && m.annotations[2].kind == .blur)
        let flat = m.flattened()
        let before = region(original, blurRect, scale: scale)
        let after = region(flat, blurRect, scale: scale)
        var changed = 0
        for i in stride(from: 0, to: min(before.count, after.count), by: 4) where abs(Int(before[i]) - Int(after[i])) > 6 { changed += 1 }
        check("blur alters exported pixels", changed > 200, "(\(changed) px)")
        check("flatten keeps pixel size", flat.width == original.width && flat.height == original.height)

        // Step badges auto-number
        m.setColor(Theme.palette[1])
        m.tool = .step
        click(c, at: CGPoint(x: 44, y: 101))
        click(c, at: CGPoint(x: 44, y: 140))
        let steps = m.annotations.filter { $0.kind == .step }.map(\.number)
        check("steps number 1,2", steps == [1, 2], "\(steps)")

        // Text
        m.setColor(Theme.palette[0])
        m.tool = .text
        click(c, at: CGPoint(x: 356, y: 372))
        c.debugType("Click here")
        c.commitEditing()
        let texts = m.annotations.filter { $0.kind == .text }
        check("text committed", texts.count == 1 && texts[0].text == "Click here")

        // Empty text is dropped
        click(c, at: CGPoint(x: 500, y: 100))
        c.commitEditing()
        check("empty text removed", m.annotations.filter { $0.kind == .text }.count == 1)

        // Select + move
        m.tool = .select
        let arrowBefore = m.annotations[0].p1
        drag(c, from: CGPoint(x: 295, y: 362), to: CGPoint(x: 315, y: 372))
        check("select moves arrow", m.annotations[0].p1 != arrowBefore)

        // Restyle selected
        let id = m.selectedID
        m.setColor(Theme.palette[2])
        check("restyle selected", id != nil && m.annotation(id!)?.color == Theme.palette[2])

        // Delete + undo
        let n = m.annotations.count
        m.deleteSelected()
        check("delete removes", m.annotations.count == n - 1)
        m.undo()
        check("undo restores", m.annotations.count == n)
        m.redo()
        check("redo reapplies", m.annotations.count == n - 1)

        // Spotlight dims outside the box
        m.tool = .spotlight
        drag(c, from: CGPoint(x: 60, y: 60), to: CGPoint(x: 300, y: 200))
        check("spotlight created", m.annotations.last?.kind == .spotlight)
        let lit = Exporter.flatten(base: m.base, annotations: [m.annotations.last!])
        let inside = region(lit, CGRect(x: 100, y: 100, width: 20, height: 20), scale: scale)
        let outside = region(lit, CGRect(x: 400, y: 380, width: 20, height: 20), scale: scale)
        let origOut = region(original, CGRect(x: 400, y: 380, width: 20, height: 20), scale: scale)
        check("spotlight dims outside only", Int(outside[0]) < Int(origOut[0]) - 40 && abs(Int(inside[0]) - Int(region(original, CGRect(x: 100, y: 100, width: 20, height: 20), scale: scale)[0])) < 4)
        m.undo()

        // Double arrow + filled rect options
        m.tool = .arrow
        m.setArrowDouble(true)
        drag(c, from: CGPoint(x: 400, y: 60), to: CGPoint(x: 520, y: 60))
        check("double arrow stored", m.annotations.last?.arrowDouble == true)
        m.tool = .rect
        m.setFilled(true)
        drag(c, from: CGPoint(x: 400, y: 90), to: CGPoint(x: 500, y: 140))
        check("filled rect stored", m.annotations.last?.filled == true)

        // Beautify composes a larger framed image and round-trips downscale
        m.beautify.enabled = true
        let framed = m.output(downscale: false)
        check("beautify adds padding", framed.image.width == original.width + Int(m.beautify.padding * scale * 2))
        let small = m.output(downscale: true)
        check("downscale to 1x", small.scale == 1 && small.image.width == framed.image.width / 2)
        m.beautify.enabled = false

        snapshot(w, to: "\(outDir)/editor-annotated.png")
        m.beautify.enabled = true
        m.tool = .select
        snapshot(w, to: "\(outDir)/editor-beautify.png")
        m.beautify.enabled = false
        m.undo(); m.undo()

        // Crop
        let wBefore = m.base.original.width
        m.tool = .crop
        drag(c, from: CGPoint(x: 40, y: 60), to: CGPoint(x: 440, y: 300))
        check("crop draft exists", m.cropDraft != nil)
        snapshot(w, to: "\(outDir)/editor-crop.png")
        m.applyCrop()
        check("crop shrinks image", m.base.original.width < wBefore && m.base.size.width == 400, "w=\(m.base.size.width)")
        m.undo()
        check("undo crop restores", m.base.original.width == wBefore)

        // Pasteboard round trip (encoding only; leaves the user's clipboard alone)
        let png = Exporter.pngData(flat, scale: scale)
        let rep = png.flatMap { NSBitmapImageRep(data: $0) }
        check("png encodes at 2x point size", rep.map { Int($0.size.width) == Int(m.base.size.width) } ?? false)

        print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

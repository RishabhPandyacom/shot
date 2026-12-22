import AppKit
import Carbon.HIToolbox
import Combine
import ServiceManagement
import SwiftUI

struct RecentCapture {
    let image: CGImage
    let scale: CGFloat
    let thumbnail: NSImage
    let date: Date
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var editors: [EditorWindowController] = []
    private var overlay: SelectionOverlay?
    private var busy = false
    private var lastRegion: CGRect? // global CoreGraphics space
    private var recents: [RecentCapture] = []
    private var cancellables = Set<AnyCancellable>()
    private var countdown: Timer?
    private var onboardingWindow: NSWindow?
    private var prefsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Always on: a capture shortcut that only works while the app happens to be open is useless.
        // Registered once; turning it off in Preferences is respected.
        if !UserDefaults.standard.bool(forKey: "didAutoRegisterLogin") {
            UserDefaults.standard.set(true, forKey: "didAutoRegisterLogin")
            if SMAppService.mainApp.status != .enabled { try? SMAppService.mainApp.register() }
        }
        buildMainMenu()
        buildStatusItem()
        registerHotkeys(announceFailures: true)
        Prefs.shared.$shortcuts.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.registerHotkeys(announceFailures: false)
        }.store(in: &cancellables)

        ScreenGrabber.warm()
        warmUp()
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Shot"))

        #if DEBUG
        if CommandLine.arguments.contains("--selftest-capture") { SelfTest.capture(); return }
        if let i = CommandLine.arguments.firstIndex(of: "--selftest"), i + 1 < CommandLine.arguments.count {
            openDemo(annotated: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                SelfTest.run(editor: self.editors.last!, outDir: CommandLine.arguments[i + 1])
            }
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--demo-snapshot"), i + 1 < CommandLine.arguments.count {
            openDemo()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                self.editors.last!.model.showToast("Copied to clipboard")
                SelfTest.snapshot(self.editors.last!.window!, to: CommandLine.arguments[i + 1])
                exit(0)
            }
            return
        }
        #endif
        if CommandLine.arguments.contains("--demo") { openDemo(); return }
        if !UserDefaults.standard.bool(forKey: "didOnboard") || !CGPreflightScreenCaptureAccess() { showOnboarding() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Pays one-time start-up costs (SwiftUI, Core Image) before the first capture.
    private func warmUp() {
        DispatchQueue.global(qos: .utility).async {
            let img = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
            let base = BaseImages(img, scale: 1)
            _ = base.blurred
            _ = base.pixelated
        }
        let model = EditorModel(base: BaseImages(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                                           space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!, scale: 1))
        let host = NSHostingView(rootView: EditorChrome(model: model, onCopy: {}, onSave: {}, dragProvider: { nil }))
        host.frame = CGRect(x: 0, y: 0, width: 800, height: 60)
        host.layoutSubtreeIfNeeded()
        _ = host.bitmapImageRepForCachingDisplay(in: host.bounds)
    }

    // MARK: Hotkeys

    private func registerHotkeys(announceFailures: Bool) {
        HotKeyCenter.shared.unregisterAll()
        var failed: [String] = []
        for action in ShotAction.allCases {
            let sc = Prefs.shared.shortcut(action)
            let ok = HotKeyCenter.shared.register(keyCode: sc.keyCode, modifiers: sc.modifiers) { [weak self] in
                self?.perform(action)
            }
            if !ok { failed.append("\(sc.glyphs) (\(action.title))") }
        }
        if announceFailures, !failed.isEmpty {
            notify("These shortcuts are already used by another app: \(failed.joined(separator: ", ")). Change them in Preferences, or use the menu bar icon.")
        }
    }

    private func perform(_ action: ShotAction) {
        switch action {
        case .region: capture(.region)
        case .repeatLast: capture(.repeatLast)
        case .screen: capture(.screen)
        case .text: capture(.text)
        }
    }

    // MARK: Menus

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Self.menuBarIcon()
        statusItem.button?.setAccessibilityLabel("Shot")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector, _ sa: ShotAction? = nil, symbol: String? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            if let sa {
                let sc = Prefs.shared.shortcut(sa)
                item.keyEquivalent = sc.key.lowercased()
                item.keyEquivalentModifierMask = sc.menuMask
            }
            if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            menu.addItem(item)
        }
        add("Capture Region or Window", #selector(menuRegion), .region, symbol: "viewfinder")
        add("Repeat Last Region", #selector(menuRepeat), .repeatLast, symbol: "arrow.counterclockwise")
        add("Capture Screen", #selector(menuScreen), .screen, symbol: "display")
        add("Copy Text from Screen", #selector(menuText), .text, symbol: "text.viewfinder")

        let timer = NSMenuItem(title: "Capture After Delay", action: nil, keyEquivalent: "")
        timer.image = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)
        let sub = NSMenu()
        for secs in [3, 5, 10] {
            let i = NSMenuItem(title: "\(secs) seconds", action: #selector(menuDelayed(_:)), keyEquivalent: "")
            i.target = self
            i.tag = secs
            sub.addItem(i)
        }
        timer.submenu = sub
        menu.addItem(timer)

        let recent = NSMenuItem(title: "Recent Captures", action: nil, keyEquivalent: "")
        recent.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)
        let rsub = NSMenu()
        if recents.isEmpty {
            let e = NSMenuItem(title: "Nothing yet", action: nil, keyEquivalent: "")
            e.isEnabled = false
            rsub.addItem(e)
        } else {
            for (i, r) in recents.enumerated() {
                let f = DateFormatter(); f.dateFormat = "h:mm:ss a"
                let item = NSMenuItem(title: "\(r.image.width / Int(r.scale)) × \(r.image.height / Int(r.scale))  ·  \(f.string(from: r.date))",
                                      action: #selector(menuRecent(_:)), keyEquivalent: "")
                item.target = self
                item.tag = i
                item.image = r.thumbnail
                rsub.addItem(item)
            }
        }
        recent.submenu = rsub
        menu.addItem(recent)

        menu.addItem(.separator())
        let prefs = NSMenuItem(title: "Preferences…", action: #selector(showPreferences), keyEquivalent: ",")
        prefs.target = self
        menu.addItem(prefs)
        let about = NSMenuItem(title: "About Shot", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        // Shot stays resident so the shortcuts are always there. Quit is a hidden escape hatch: hold ⌥ while opening the menu.
        if NSEvent.modifierFlags.contains(.option) {
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit Shot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        }
    }

    private func buildMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu(); appItem.submenu = appMenu
        appMenu.addItem(withTitle: "About Shot", action: #selector(showAbout), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Preferences…", action: #selector(showPreferences), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Shot", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")

        let fileItem = NSMenuItem(); main.addItem(fileItem)
        let file = NSMenu(title: "File"); fileItem.submenu = file
        file.addItem(withTitle: "Save…", action: Selector(("saveDocument:")), keyEquivalent: "s")
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit"); editItem.submenu = edit
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Delete", action: Selector(("delete:")), keyEquivalent: "\u{8}").keyEquivalentModifierMask = []

        let winItem = NSMenuItem(); main.addItem(winItem)
        let win = NSMenu(title: "Window"); winItem.submenu = win
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        NSApp.windowsMenu = win

        NSApp.mainMenu = main
    }

    static func menuBarIcon() -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()
            let len: CGFloat = 5, m: CGFloat = 2.5, w: CGFloat = 1.7
            let path = NSBezierPath()
            path.lineWidth = w
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            let lo = m, hi = 18 - m
            for (cx, cy, dx, dy) in [(lo, lo, 1.0, 1.0), (hi, lo, -1.0, 1.0), (lo, hi, 1.0, -1.0), (hi, hi, -1.0, -1.0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
                path.move(to: NSPoint(x: cx + dx * len, y: cy))
                path.line(to: NSPoint(x: cx, y: cy))
                path.line(to: NSPoint(x: cx, y: cy + dy * len))
            }
            path.stroke()
            NSBezierPath(ovalIn: NSRect(x: 9 - 2.4, y: 9 - 2.4, width: 4.8, height: 4.8)).fill()
            return true
        }
        img.isTemplate = true
        return img
    }

    // MARK: Menu actions

    @objc private func menuRegion() { capture(.region) }
    @objc private func menuRepeat() { capture(.repeatLast) }
    @objc private func menuScreen() { capture(.screen) }
    @objc private func menuText() { capture(.text) }

    @objc private func menuDelayed(_ sender: NSMenuItem) {
        guard !busy, countdown == nil else { return }
        var left = sender.tag
        statusItem.button?.image = nil
        statusItem.button?.title = "\(left)"
        countdown = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            guard let self else { return }
            left -= 1
            if left > 0 {
                self.statusItem.button?.title = "\(left)"
            } else {
                t.invalidate()
                self.countdown = nil
                self.statusItem.button?.title = ""
                self.statusItem.button?.image = Self.menuBarIcon()
                self.capture(.region)
            }
        }
    }

    @objc private func menuRecent(_ sender: NSMenuItem) {
        guard sender.tag < recents.count else { return }
        let r = recents[sender.tag]
        openEditor(image: r.image, scale: r.scale, screen: NSScreen.main, remember: false)
    }

    @objc private func showPreferences() {
        if prefsWindow == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Shot Preferences"
            w.titlebarAppearsTransparent = true
            w.backgroundColor = Theme.canvas
            w.appearance = NSAppearance(named: .darkAqua)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: PreferencesView())
            w.center()
            prefsWindow = w
        }
        bringToFront(prefsWindow!)
    }

    private func showOnboarding() {
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.backgroundColor = Theme.canvas
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: OnboardingView { [weak self] in
            UserDefaults.standard.set(true, forKey: "didOnboard")
            // Always on: a capture tool has to be ready the moment you reach for it.
            if SMAppService.mainApp.status != .enabled { try? SMAppService.mainApp.register() }
            self?.onboardingWindow?.close()
        })
        w.center()
        onboardingWindow = w
        bringToFront(w)
    }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: NSAttributedString(string: "Capture, annotate, paste.\nMade by Rishabh Pandya.",
                                         attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor,
                                                      .paragraphStyle: { let p = NSMutableParagraphStyle(); p.alignment = .center; return p }()]),
        ])
    }

    private func bringToFront(_ w: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
    }

    // MARK: Capture flow

    enum Mode { case region, screen, repeatLast, text }

    func capture(_ mode: Mode) {
        guard !busy, overlay == nil else { return }
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            showOnboarding()
            return
        }
        busy = true
        Task { @MainActor in
            do {
                let shots = try await ScreenGrabber.grabAll()
                guard !shots.isEmpty else { busy = false; return }
                switch mode {
                case .region, .text:
                    let o = SelectionOverlay()
                    overlay = o
                    o.present(shots: shots, mode: mode == .text ? .text : .region) { [weak self] result in
                        guard let self else { return }
                        self.overlay = nil
                        self.busy = false
                        guard let result, let image = result.cropped else { return }
                        if mode == .text {
                            self.recognizeText(in: image, on: result.shot.screen)
                        } else {
                            self.lastRegion = result.globalRect
                            self.openEditor(image: image, scale: result.shot.scale, screen: result.shot.screen)
                        }
                    }
                case .screen:
                    let mouse = NSEvent.mouseLocation
                    let shot = shots.first { $0.screen.frame.contains(mouse) } ?? shots[0]
                    busy = false
                    openEditor(image: shot.image, scale: shot.scale, screen: shot.screen)
                case .repeatLast:
                    busy = false
                    guard let g = lastRegion,
                          let shot = shots.first(where: { $0.screen.cgFrame.contains(CGPoint(x: g.midX, y: g.midY)) }) else {
                        HUD.shared.show("No previous region yet", symbol: "arrow.counterclockwise", tint: Color(hex: 0xffc533))
                        return
                    }
                    let local = g.offsetBy(dx: -shot.screen.cgFrame.minX, dy: -shot.screen.cgFrame.minY)
                    if let image = SelectionResult.crop(shot, local) {
                        openEditor(image: image, scale: shot.scale, screen: shot.screen)
                    }
                }
            } catch {
                busy = false
                notify("Capture failed: \(error.localizedDescription)")
            }
        }
    }

    private func recognizeText(in image: CGImage, on screen: NSScreen) {
        Task { @MainActor in
            let text = await OCR.recognize(image).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                HUD.shared.show("No text found", symbol: "text.magnifyingglass", tint: Color(hex: 0xffc533), on: screen)
            } else {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                let words = text.split { $0.isWhitespace }.count
                HUD.shared.show("Copied \(words) word\(words == 1 ? "" : "s")", symbol: "text.viewfinder", on: screen)
                playShutter()
            }
        }
    }

    private func openEditor(image: CGImage, scale: CGFloat, screen: NSScreen?, remember: Bool = true) {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        let c = EditorWindowController(image: image, scale: scale, screen: screen)
        c.onClose = { [weak self] c in self?.editorClosed(c) }
        editors.append(c)
        c.present()
        playShutter()
    }

    private func editorClosed(_ c: EditorWindowController) {
        let final = c.model.flattened()
        let scale = c.model.base.scale
        remember(final, scale: scale)
        c.autoSaveIfNeeded(final, scale: scale)
        editors.removeAll { $0 === c }
        if editors.isEmpty {
            DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
        }
    }

    private func remember(_ image: CGImage, scale: CGFloat) {
        let h: CGFloat = 40
        let aspect = CGFloat(image.width) / CGFloat(image.height)
        let thumb = NSImage(cgImage: image, size: NSSize(width: h * aspect, height: h))
        recents.insert(RecentCapture(image: image, scale: scale, thumbnail: thumb, date: Date()), at: 0)
        if recents.count > 8 { recents.removeLast() }
    }

    private func playShutter() {
        guard Prefs.shared.playSound else { return }
        (NSSound(named: "Pop") ?? NSSound(named: "Tink"))?.play()
    }

    private func notify(_ text: String) {
        let alert = NSAlert()
        alert.messageText = "Shot"
        alert.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: Demo (used for development and README screenshots)

    private func openDemo(annotated: Bool = true) {
        let scale: CGFloat = 2
        let w = 760, h = 460
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: w * 2, height: h * 2, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let bg = NSGradient(colors: [NSColor(hex: 0xf4f6fb), NSColor(hex: 0xe4e9f4)])!
        bg.draw(in: NSRect(x: 0, y: 0, width: w, height: h), angle: -60)
        NSColor.white.setFill()
        NSBezierPath(roundedRect: NSRect(x: 40, y: 60, width: 680, height: 340), xRadius: 14, yRadius: 14).fill()
        let title: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 22, weight: .semibold), .foregroundColor: NSColor(hex: 0x18191a)]
        let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor(hex: 0x555a66)]
        ("Quarterly summary" as NSString).draw(at: NSPoint(x: 70, y: 345), withAttributes: title)
        ("Revenue is up 18% on the previous quarter, driven by the new onboarding flow." as NSString).draw(at: NSPoint(x: 70, y: 315), withAttributes: body)
        ("Customer email: rishabh@example.com" as NSString).draw(at: NSPoint(x: 70, y: 270), withAttributes: body)
        ("Card number: 4242 4242 4242 4242" as NSString).draw(at: NSPoint(x: 70, y: 240), withAttributes: body)
        NSColor(hex: 0x4f6bff).setFill()
        NSBezierPath(roundedRect: NSRect(x: 70, y: 110, width: 160, height: 44), xRadius: 10, yRadius: 10).fill()
        ("Upgrade plan" as NSString).draw(at: NSPoint(x: 100, y: 122), withAttributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white])
        NSGraphicsContext.restoreGraphicsState()
        guard let image = ctx.makeImage() else { return }
        openEditor(image: image, scale: scale, screen: NSScreen.main)
        guard annotated, let m = editors.last?.model else { return }
        let red = Theme.palette[0], blue = Theme.palette[3], yellow = Theme.palette[1]
        var arrow = Annotation(kind: .arrow, at: CGPoint(x: 345, y: 388), color: red, lineWidth: 4)
        arrow.p2 = CGPoint(x: 242, y: 336)
        m.add(arrow)
        var rect = Annotation(kind: .rect, at: CGPoint(x: 62, y: 82), color: blue, lineWidth: 2)
        rect.p2 = CGPoint(x: 252, y: 120)
        m.add(rect)
        var b1 = Annotation(kind: .blur, at: CGPoint(x: 172, y: 166), color: red, lineWidth: 4)
        b1.p2 = CGPoint(x: 332, y: 190)
        m.add(b1)
        var b2 = Annotation(kind: .pixelate, at: CGPoint(x: 156, y: 198), color: red, lineWidth: 4)
        b2.p2 = CGPoint(x: 312, y: 222)
        m.add(b2)
        var step = Annotation(kind: .step, at: CGPoint(x: 44, y: 101), color: yellow, lineWidth: 4)
        step.number = 1
        m.add(step)
        var text = Annotation(kind: .text, at: CGPoint(x: 356, y: 372), color: red, lineWidth: 4)
        text.text = "Click here"
        m.add(text)
        m.selectedID = nil
        m.checkpoint()
    }
}

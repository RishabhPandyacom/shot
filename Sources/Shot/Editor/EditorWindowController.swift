import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class EditorWindowController: NSWindowController, NSWindowDelegate {
    let model: EditorModel
    let canvas: CanvasView
    private var copyWork: DispatchWorkItem?
    var onClose: ((EditorWindowController) -> Void)?

    init(image: CGImage, scale: CGFloat, screen: NSScreen?) {
        let base = BaseImages(image, scale: scale)
        model = EditorModel(base: base)
        canvas = CanvasView(model: model)

        let visible = (screen ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let size = base.size
        let want = CGSize(width: max(760, size.width + 88), height: max(480, size.height + 156))
        let content = CGSize(width: min(want.width, visible.width * 0.94), height: min(want.height, visible.height * 0.94))

        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: content),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = Theme.canvas
        window.appearance = NSAppearance(named: .darkAqua)
        window.minSize = CGSize(width: 760, height: 480)
        window.isReleasedWhenClosed = false
        window.title = "Shot"
        window.setFrameOrigin(CGPoint(
            x: visible.midX - window.frame.width / 2,
            y: visible.midY - window.frame.height / 2
        ))
        super.init(window: window)
        window.delegate = self

        let root = NSView(frame: CGRect(origin: .zero, size: content))
        canvas.frame = root.bounds
        canvas.autoresizingMask = [.width, .height]
        root.addSubview(canvas)

        let chrome = NSHostingView(rootView: EditorChrome(
            model: model,
            onCopy: { [weak self] in self?.copy(announce: true) },
            onSave: { [weak self] in self?.save() },
            dragProvider: { [weak self] in self?.dragProvider() }
        ))
        chrome.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(chrome)

        let toast = NSHostingView(rootView: ToastView(model: model))
        toast.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(toast)

        NSLayoutConstraint.activate([
            chrome.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            chrome.topAnchor.constraint(equalTo: root.topAnchor, constant: 30),
            toast.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            toast.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: 0),
        ])
        window.contentView = root

        canvas.onCopy = { [weak self] in self?.copy(announce: true) }
        canvas.onSave = { [weak self] in self?.save() }
        canvas.onClose = { [weak self] in self?.close() }
        model.onCommit = { [weak self] in self?.scheduleCopy() }
    }

    required init?(coder: NSCoder) { fatalError() }

    func present() {
        copy(announce: false)
        model.showToast("Copied to clipboard")
        guard let window else { return }
        activateNow()
        window.makeFirstResponder(canvas)
        // The overlay is a non-activating panel, so the system may still consider the
        // previous app frontmost. Keep asking until we really are.
        for delay in [0.03, 0.1, 0.25] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, let w = self.window, w.isVisible else { return }
                if !NSApp.isActive || !w.isKeyWindow || NSWorkspace.shared.frontmostApplication?.processIdentifier != getpid() { self.activateNow() }
            }
        }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            window.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                window.animator().alphaValue = 1
            }
        }
    }

    private func activateNow() {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    // MARK: Clipboard, save, drag

    private func scheduleCopy() {
        copyWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.copy(announce: false, quiet: true) }
        copyWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    func copy(announce: Bool, quiet: Bool = false) {
        let out = model.output(downscale: Prefs.shared.downscaleTo1x)
        Clipboard.copy(out.image, scale: out.scale)
        if announce { model.showToast("Copied to clipboard") }
    }

    func save() {
        guard let window else { return }
        let prefs = Prefs.shared
        let panel = NSSavePanel()
        panel.allowedContentTypes = prefs.format == .png ? [.png, .jpeg] : [.jpeg, .png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = Self.defaultName(ext: prefs.format == .png ? "png" : "jpg")
        panel.directoryURL = UserDefaults.standard.url(forKey: "lastSaveDir")
            ?? FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            let ext = url.pathExtension.lowercased()
            let type: UTType = (ext == "jpg" || ext == "jpeg") ? .jpeg : .png
            let out = self.model.output(downscale: prefs.downscaleTo1x)
            guard let data = Exporter.data(out.image, scale: out.scale, type: type) else { return }
            do {
                try data.write(to: url)
                UserDefaults.standard.set(url.deletingLastPathComponent(), forKey: "lastSaveDir")
                self.model.showToast("Saved \(url.lastPathComponent)")
            } catch {
                NSAlert(error: error).beginSheetModal(for: window)
            }
        }
    }

    /// Writes the finished image to a temp file so it can be dragged into any app.
    private func dragProvider() -> NSItemProvider? {
        let out = model.output(downscale: Prefs.shared.downscaleTo1x)
        guard let data = Exporter.pngData(out.image, scale: out.scale) else { return nil }
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Shot", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(Self.defaultName(ext: "png"))
        guard (try? data.write(to: url)) != nil else { return nil }
        return NSItemProvider(contentsOf: url)
    }

    func autoSaveIfNeeded(_ flat: CGImage, scale: CGFloat) {
        let prefs = Prefs.shared
        guard prefs.autoSaveEnabled, let folder = prefs.autoSaveFolder else { return }
        var image = Beautify.compose(flat, scale: scale, settings: model.beautify)
        var s = scale
        if prefs.downscaleTo1x, s > 1 { image = Beautify.downscaled(image, by: s); s = 1 }
        let jpeg = prefs.format == .jpeg
        guard let data = Exporter.data(image, scale: s, type: jpeg ? .jpeg : .png) else { return }
        try? data.write(to: folder.appendingPathComponent(Self.defaultName(ext: jpeg ? "jpg" : "png")))
    }

    private static func defaultName(ext: String) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' h.mm.ss a"
        return "Shot \(f.string(from: Date())).\(ext)"
    }

    func windowWillClose(_ notification: Notification) {
        copyWork?.cancel()
        onClose?(self)
    }
}

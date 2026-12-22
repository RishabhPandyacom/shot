import AppKit
import ScreenCaptureKit

struct ScreenImage {
    let screen: NSScreen
    let image: CGImage
    let scale: CGFloat
}

struct WindowInfo {
    let frame: CGRect // global, top-left origin (CoreGraphics space)
    let owner: String
}

enum ScreenGrabber {
    private static var cached: SCShareableContent?
    private static var observing = false

    /// Fetches the display list ahead of time so the first capture is fast.
    static func warm() {
        if !observing {
            observing = true
            NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
                cached = nil
                warm()
            }
        }
        Task { cached = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
    }

    private static func content() async throws -> SCShareableContent {
        if let cached { return cached }
        let c = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        cached = c
        return c
    }

    static func grabAll() async throws -> [ScreenImage] {
        let content = try await content()
        let pairs: [(NSScreen, SCDisplay)] = NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  let display = content.displays.first(where: { $0.displayID == id }) else { return nil }
            return (screen, display)
        }
        if pairs.count < NSScreen.screens.count { cached = nil } // stale display list; refresh next time
        return try await withThrowingTaskGroup(of: (Int, ScreenImage).self) { group in
            for (i, pair) in pairs.enumerated() {
                group.addTask { (i, try await grab(screen: pair.0, display: pair.1)) }
            }
            var out: [(Int, ScreenImage)] = []
            for try await r in group { out.append(r) }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    private static func grab(screen: NSScreen, display: SCDisplay) async throws -> ScreenImage {
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let cfg = SCStreamConfiguration()
        let scale = screen.backingScaleFactor
        cfg.width = Int(CGFloat(display.width) * scale)
        cfg.height = Int(CGFloat(display.height) * scale)
        cfg.showsCursor = false
        cfg.captureResolution = .best
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        return ScreenImage(screen: screen, image: image, scale: scale)
    }

    /// Visible, normal-layer windows front-to-back. Bounds only, so no extra permission.
    static func visibleWindows() -> [WindowInfo] {
        let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else { return [] }
        let me = getpid()
        return list.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  (w[kCGWindowOwnerPID as String] as? Int32) != me,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: b),
                  frame.width > 40, frame.height > 30 else { return nil }
            return WindowInfo(frame: frame, owner: w[kCGWindowOwnerName as String] as? String ?? "")
        }
    }
}

extension NSScreen {
    /// Frame in CoreGraphics global space (top-left origin).
    var cgFrame: CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? frame.height
        return CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
    }
}

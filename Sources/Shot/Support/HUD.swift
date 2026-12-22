import AppKit
import SwiftUI

/// A small, non-activating confirmation pill shown near the bottom of a screen.
final class HUD {
    static let shared = HUD()
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    func show(_ text: String, symbol: String = "checkmark.circle.fill", tint: Color = Color(hex: 0x59d499), on screen: NSScreen? = nil) {
        let target = screen ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let target else { return }

        let host = NSHostingView(rootView: HUDView(text: text, symbol: symbol, tint: tint))
        let size = host.fittingSize
        let p = panel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.level = .statusBar
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel = p
            return p
        }()
        p.contentView = host
        let f = target.visibleFrame
        p.setFrame(CGRect(x: f.midX - size.width / 2, y: f.minY + 72, width: size.width, height: size.height), display: true)
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            p.animator().alphaValue = 1
        }
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak p] in
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                p?.animator().alphaValue = 0
            }, completionHandler: { p?.orderOut(nil) })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
    }
}

private struct HUDView: View {
    let text: String
    let symbol: String
    let tint: Color

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).foregroundStyle(UI.ink)
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(Capsule().fill(UI.surface.opacity(0.97)))
        .overlay(Capsule().strokeBorder(UI.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 14, y: 5)
        .padding(20)
        .environment(\.colorScheme, .dark)
    }
}

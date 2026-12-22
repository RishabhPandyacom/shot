import AppKit
import SwiftUI

/// Click, then press a combination. Requires at least ⌘, ⌃ or ⌥ so plain typing can't be hijacked.
struct ShortcutRecorder: NSViewRepresentable {
    @Binding var shortcut: Shortcut

    func makeNSView(context: Context) -> RecorderView {
        let v = RecorderView()
        v.onChange = { shortcut = $0 }
        v.shortcut = shortcut
        return v
    }

    func updateNSView(_ v: RecorderView, context: Context) {
        v.shortcut = shortcut
        v.needsDisplay = true
    }
}

final class RecorderView: NSView {
    var shortcut = Shortcut.defaults[.region]!
    var onChange: ((Shortcut) -> Void)?
    private var recording = false { didSet { needsDisplay = true } }

    override var acceptsFirstResponder: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 124, height: 26) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        recording = true
    }

    override func resignFirstResponder() -> Bool {
        recording = false
        return super.resignFirstResponder()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording else { return false }
        handle(event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        if recording { handle(event) } else { super.keyDown(with: event) }
    }

    private func handle(_ event: NSEvent) {
        if event.keyCode == 53 { recording = false; return } // esc cancels
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard !flags.intersection([.command, .control, .option]).isEmpty,
              let key = event.charactersIgnoringModifiers?.uppercased(), let ch = key.first, ch.isLetter || ch.isNumber || ch.isPunctuation else {
            NSSound.beep()
            return
        }
        let s = Shortcut(keyCode: Int(event.keyCode), modifiers: Shortcut.carbonMask(flags), key: String(ch))
        shortcut = s
        onChange?(s)
        recording = false
        window?.makeFirstResponder(nil)
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7)
        (recording ? NSColor(hex: 0x1a1b1c) : NSColor(hex: 0x101111)).setFill()
        path.fill()
        (recording ? Theme.accent : Theme.hairline).setStroke()
        path.lineWidth = 1
        path.stroke()
        let text = (recording ? "Press keys…" : shortcut.glyphs) as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: recording ? Theme.mute : Theme.ink,
        ]
        let sz = text.size(withAttributes: attrs)
        text.draw(at: NSPoint(x: (bounds.width - sz.width) / 2, y: (bounds.height - sz.height) / 2), withAttributes: attrs)
    }
}

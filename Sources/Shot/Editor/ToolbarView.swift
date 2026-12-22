import SwiftUI

private let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
private let spring = Animation.spring(response: 0.28, dampingFraction: 0.84)

/// One floating glass bar. Per-tool options live in a popover, not a second row.
struct EditorChrome: View {
    @ObservedObject var model: EditorModel
    var onCopy: () -> Void
    var onSave: () -> Void
    var dragProvider: () -> NSItemProvider?

    var body: some View {
        ToolbarView(model: model, onCopy: onCopy, onSave: onSave, dragProvider: dragProvider)
            .padding(.horizontal, 28)   // room for the shadow so the hosting view never clips it
            .padding(.top, 8)
            .padding(.bottom, 36)
    }
}

struct ToolbarView: View {
    @ObservedObject var model: EditorModel
    var onCopy: () -> Void
    var onSave: () -> Void
    var dragProvider: () -> NSItemProvider? = { nil }

    private static let groups: [[ToolKind]] = [
        [.select],
        [.arrow, .line, .rect, .ellipse, .pen],
        [.highlight, .spotlight, .text, .step],
        [.blur, .pixelate, .crop],
    ]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(Self.groups.enumerated()), id: \.offset) { i, group in
                if i > 0 { Divider2() }
                ForEach(group) { tool in
                    ToolButton(tool: tool, selected: model.tool == tool) { model.tool = tool }
                }
            }
            Divider2()
            StyleButton(model: model)
            BeautifyButton(model: model)
            Divider2()
            IconButton(symbol: "arrow.uturn.backward", help: "Undo  ⌘Z", enabled: model.canUndo) { model.undo() }
            IconButton(symbol: "arrow.uturn.forward", help: "Redo  ⇧⌘Z", enabled: model.canRedo) { model.redo() }
            DragHandle(provider: dragProvider)
            IconButton(symbol: "square.and.arrow.down", help: "Save…  ⌘S", enabled: true, action: onSave)
            CopyButton(action: onCopy)
        }
        .padding(6)
        .glass(radius: 16)
        .animation(reduceMotion ? nil : spring, value: model.tool)
    }
}

// MARK: - Glass

/// Frosted material, a soft top sheen and a gradient hairline that catches light along the edge.
struct GlassBackground: View {
    var radius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            VisualEffect(material: .hudWindow)
            LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.0)], startPoint: .top, endPoint: .center)
            LinearGradient(colors: [UI.accent.opacity(0.0), UI.accent.opacity(0.10)], startPoint: .leading, endPoint: .trailing)
        }
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                LinearGradient(
                    stops: [
                        .init(color: Color.white.opacity(0.42), location: 0.0),
                        .init(color: Color.white.opacity(0.07), location: 0.35),
                        .init(color: UI.accent.opacity(0.10), location: 0.65),
                        .init(color: UI.accent.opacity(0.55), location: 1.0),
                    ],
                    startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1)
        )
        .overlay(
            // Inner top highlight, the thin bright line on the lip of a glass edge.
            shape.inset(by: 1).stroke(
                LinearGradient(colors: [Color.white.opacity(0.16), .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.25)),
                lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.55), radius: 22, y: 10)
        .shadow(color: UI.accent.opacity(0.10), radius: 28, y: 14)
    }
}

extension View {
    func glass(radius: CGFloat) -> some View {
        background(GlassBackground(radius: radius)).environment(\.colorScheme, .dark)
    }
}

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .withinWindow
        v.state = .active
        v.appearance = NSAppearance(named: .darkAqua)
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

// MARK: - Style & Beautify popovers

private struct StyleButton: View {
    @ObservedObject var model: EditorModel
    @StateObject private var hover = HoverState()
    @StateObject private var open = HoverState()

    private var hasOptions: Bool {
        let k = model.activeKind
        return k.usesColor || k.usesSize
    }

    var body: some View {
        Button { open.on.toggle() } label: {
            HStack(spacing: 5) {
                ZStack {
                    Circle().fill(model.activeKind.usesColor ? Color(nsColor: model.color.ns) : UI.mute.opacity(0.5)).frame(width: 14, height: 14)
                    Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1).frame(width: 14, height: 14)
                }
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(UI.mute)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hover.on || open.on ? Color.white.opacity(0.07) : .clear))
        }
        .buttonStyle(.plain)
        .opacity(hasOptions ? 1 : 0.35)
        .disabled(!hasOptions)
        .onHover { hover.on = $0 }
        .help("Colour and size")
        .accessibilityLabel("Colour and size")
        .popover(isPresented: Binding(get: { open.on }, set: { open.on = $0 }), arrowEdge: .bottom) {
            StyleOptions(model: model).padding(14)
        }
    }
}

private struct StyleOptions: View {
    @ObservedObject var model: EditorModel
    private var kind: ToolKind { model.activeKind }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if kind.usesColor {
                label("Colour")
                HStack(spacing: 7) {
                    ForEach(Theme.palette, id: \.self) { c in Swatch(color: c, selected: model.color == c) { model.setColor(c) } }
                }
            }
            if kind.usesSize {
                label("Size")
                HStack(spacing: 4) {
                    ForEach([2, 4, 7] as [CGFloat], id: \.self) { w in WidthButton(width: w, selected: model.lineWidth == w) { model.setLineWidth(w) } }
                }
            }
            if kind == .arrow {
                label("Heads")
                Segmented(items: [("arrow.right", "Single arrow", !model.arrowDouble), ("arrow.left.and.right", "Double arrow", model.arrowDouble)]) { model.setArrowDouble($0 == 1) }
            }
            if kind == .rect || kind == .ellipse {
                label("Fill")
                Segmented(items: [("square", "Outline", !model.filled), ("square.fill", "Filled", model.filled)]) { model.setFilled($0 == 1) }
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private func label(_ t: String) -> some View {
        Text(t.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(UI.mute)
    }
}

private struct BeautifyButton: View {
    @ObservedObject var model: EditorModel
    @StateObject private var hover = HoverState()
    @StateObject private var open = HoverState()

    var body: some View {
        let on = model.beautify.enabled
        Button {
            if on { open.on.toggle() } else { model.beautify.enabled = true; model.onCommit?(); open.on = true }
        } label: {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 28)
                .foregroundStyle(on ? UI.accent : (hover.on ? UI.ink : UI.mute))
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? UI.accent.opacity(0.16) : (hover.on ? Color.white.opacity(0.07) : .clear)))
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .help("Beautify: backdrop, padding and shadow")
        .accessibilityLabel("Beautify")
        .accessibilityAddTraits(on ? .isSelected : [])
        .popover(isPresented: Binding(get: { open.on }, set: { open.on = $0 }), arrowEdge: .bottom) {
            BeautifyOptions(model: model).padding(14)
        }
    }
}

private struct BeautifyOptions: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("BEAUTIFY").font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(UI.mute)
                Spacer()
                Toggle("", isOn: Binding(get: { model.beautify.enabled }, set: { model.beautify.enabled = $0; model.onCommit?() }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            HStack(spacing: 7) {
                ForEach(BackdropPreset.all) { p in
                    Button { model.beautify.preset = p.id; model.onCommit?() } label: {
                        ZStack {
                            Circle().fill(LinearGradient(colors: p.colors.map { Color(hex: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 18, height: 18)
                            Circle().strokeBorder(Color.white.opacity(0.2), lineWidth: 1).frame(width: 18, height: 18)
                            if model.beautify.preset == p.id { Circle().strokeBorder(Color.white, lineWidth: 1.5).frame(width: 25, height: 25) }
                        }
                        .frame(width: 25, height: 25)
                    }
                    .buttonStyle(.plain).help(p.name).accessibilityLabel("\(p.name) backdrop")
                }
            }
            HStack(spacing: 14) {
                Segmented(items: BeautifySettings.paddings.enumerated().map { i, v in
                    (["s.square", "m.square", "l.square"][i], "Padding \(Int(v))", model.beautify.padding == v)
                }) { model.beautify.padding = BeautifySettings.paddings[$0]; model.onCommit?() }
                Segmented(items: [("square", "Square corners", !model.beautify.rounded), ("app", "Rounded corners", model.beautify.rounded)]) {
                    model.beautify.rounded = $0 == 1; model.onCommit?()
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Controls

private struct Divider2: View {
    var body: some View {
        Rectangle()
            .fill(LinearGradient(colors: [.clear, Color.white.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom))
            .frame(width: 1, height: 20).padding(.horizontal, 4)
    }
}

private struct ToolButton: View {
    let tool: ToolKind
    let selected: Bool
    let action: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        Button(action: action) {
            Image(systemName: tool.symbol)
                .font(.system(size: 13.5, weight: .medium))
                .frame(width: 30, height: 28)
                .foregroundStyle(selected ? Color.white : (hover.on ? UI.ink : UI.mute))
                .background(
                    ZStack {
                        if selected {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(LinearGradient(colors: [Color.white.opacity(0.20), Color.white.opacity(0.07)], startPoint: .top, endPoint: .bottom))
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.5), Color.white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                        } else if hover.on {
                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.07))
                        }
                    }
                )
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .help("\(tool.title)  \(String(tool.key).uppercased())")
        .accessibilityLabel(tool.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct IconButton: View {
    let symbol: String
    let help: String
    let enabled: Bool
    let action: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 28)
                .foregroundStyle(enabled ? (hover.on ? UI.ink : UI.body) : UI.mute.opacity(0.35))
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hover.on && enabled ? Color.white.opacity(0.07) : .clear))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hover.on = $0 }
        .help(help)
        .accessibilityLabel(help.components(separatedBy: "  ").first ?? help)
    }
}

private struct CopyButton: View {
    let action: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text("Copy").font(.system(size: 12.5, weight: .semibold))
                Keycap("⌘C")
            }
            .padding(.horizontal, 11)
            .frame(height: 30)
            .foregroundStyle(Color.black)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LinearGradient(colors: [Color.white, Color(hex: 0xdfe6ee)], startPoint: .top, endPoint: .bottom))
            )
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.6), lineWidth: 1))
            .shadow(color: UI.accent.opacity(hover.on ? 0.45 : 0.22), radius: hover.on ? 12 : 8, y: 2)
            .scaleEffect(hover.on && !reduceMotion ? 1.02 : 1)
            .animation(reduceMotion ? nil : spring, value: hover.on)
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .help("Copy to clipboard  ⌘C")
        .accessibilityLabel("Copy to clipboard")
        .padding(.leading, 4)
    }
}

private struct Swatch: View {
    let color: RGBA
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(Color(nsColor: color.ns)).frame(width: 18, height: 18)
                Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1).frame(width: 18, height: 18)
                if selected { Circle().strokeBorder(Color.white, lineWidth: 1.5).frame(width: 25, height: 25) }
            }
            .frame(width: 26, height: 26)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Colour")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct WidthButton: View {
    let width: CGFloat
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(selected ? UI.ink : UI.mute)
                .frame(width: 4 + width, height: 4 + width)
                .frame(width: 34, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Color.white.opacity(0.12) : Color.white.opacity(0.04)))
        }
        .buttonStyle(.plain)
        .help("Size \(Int(width))")
        .accessibilityLabel("Size \(Int(width))")
    }
}

/// Small icon segmented control.
private struct Segmented: View {
    let items: [(symbol: String, help: String, on: Bool)]
    let pick: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                Button { pick(i) } label: {
                    Image(systemName: item.symbol)
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 30, height: 26)
                        .foregroundStyle(item.on ? UI.ink : UI.mute)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(item.on ? Color.white.opacity(0.14) : Color.white.opacity(0.04)))
                }
                .buttonStyle(.plain)
                .help(item.help)
                .accessibilityLabel(item.help)
                .accessibilityAddTraits(item.on ? .isSelected : [])
            }
        }
    }
}

/// Drag the finished image straight into Slack, Mail or Finder.
private struct DragHandle: View {
    let provider: () -> NSItemProvider?
    @StateObject private var hover = HoverState()

    var body: some View {
        Image(systemName: "hand.draw")
            .font(.system(size: 13, weight: .medium))
            .frame(width: 30, height: 28)
            .foregroundStyle(hover.on ? UI.ink : UI.body)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hover.on ? Color.white.opacity(0.07) : .clear))
            .onHover { hover.on = $0 }
            .onDrag { provider() ?? NSItemProvider() }
            .help("Drag the image into another app")
            .accessibilityLabel("Drag image out")
    }
}

struct Keycap: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(Color.black.opacity(0.55))
            .padding(.horizontal, 4)
            .frame(height: 17)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.black.opacity(0.09)))
    }
}

struct ToastView: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        Group {
            if let text = model.toast {
                HStack(spacing: 7) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(hex: 0x59d499))
                    Text(text).foregroundStyle(UI.ink)
                }
                .font(.system(size: 12.5, weight: .medium))
                .padding(.horizontal, 13)
                .frame(height: 32)
                .glass(radius: 16)
                .padding(.horizontal, 28).padding(.bottom, 14).padding(.top, 20)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .accessibilityLabel(text)
            }
        }
        .animation(reduceMotion ? nil : spring, value: model.toast)
    }
}

final class HoverState: ObservableObject {
    @Published var on = false
}

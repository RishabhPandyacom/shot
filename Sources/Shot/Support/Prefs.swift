import AppKit
import Carbon.HIToolbox
import Combine

enum ShotAction: String, CaseIterable, Identifiable {
    case region, repeatLast, screen, text
    var id: String { rawValue }

    var title: String {
        switch self {
        case .region: "Capture region or window"
        case .repeatLast: "Repeat last region"
        case .screen: "Capture screen"
        case .text: "Copy text from screen"
        }
    }
}

struct Shortcut: Codable, Equatable {
    var keyCode: Int
    var modifiers: Int // Carbon modifier mask
    var key: String    // display character

    var glyphs: String {
        var s = ""
        if modifiers & controlKey != 0 { s += "⌃" }
        if modifiers & optionKey != 0 { s += "⌥" }
        if modifiers & shiftKey != 0 { s += "⇧" }
        if modifiers & cmdKey != 0 { s += "⌘" }
        return s + key.uppercased()
    }

    var menuMask: NSEvent.ModifierFlags {
        var m: NSEvent.ModifierFlags = []
        if modifiers & controlKey != 0 { m.insert(.control) }
        if modifiers & optionKey != 0 { m.insert(.option) }
        if modifiers & shiftKey != 0 { m.insert(.shift) }
        if modifiers & cmdKey != 0 { m.insert(.command) }
        return m
    }

    static func carbonMask(_ f: NSEvent.ModifierFlags) -> Int {
        var m = 0
        if f.contains(.control) { m |= controlKey }
        if f.contains(.option) { m |= optionKey }
        if f.contains(.shift) { m |= shiftKey }
        if f.contains(.command) { m |= cmdKey }
        return m
    }

    static let defaults: [ShotAction: Shortcut] = [
        .region: Shortcut(keyCode: kVK_ANSI_4, modifiers: cmdKey, key: "4"),
        .repeatLast: Shortcut(keyCode: kVK_ANSI_5, modifiers: cmdKey, key: "5"),
        .screen: Shortcut(keyCode: kVK_ANSI_6, modifiers: cmdKey, key: "6"),
        .text: Shortcut(keyCode: kVK_ANSI_7, modifiers: cmdKey, key: "7"),
    ]
}

enum ImageFormat: String, CaseIterable, Identifiable {
    case png, jpeg
    var id: String { rawValue }
    var title: String { self == .png ? "PNG" : "JPEG" }
}

/// User preferences, persisted in UserDefaults.
final class Prefs: ObservableObject {
    static let shared = Prefs()
    private let d = UserDefaults.standard

    @Published var shortcuts: [ShotAction: Shortcut] { didSet { saveShortcuts() } }
    @Published var autoSaveEnabled: Bool { didSet { d.set(autoSaveEnabled, forKey: "autoSaveEnabled") } }
    @Published var autoSaveFolder: URL? { didSet { d.set(autoSaveFolder, forKey: "autoSaveFolder") } }
    @Published var format: ImageFormat { didSet { d.set(format.rawValue, forKey: "format") } }
    @Published var downscaleTo1x: Bool { didSet { d.set(downscaleTo1x, forKey: "downscaleTo1x") } }
    @Published var playSound: Bool { didSet { d.set(playSound, forKey: "playSound") } }
    @Published var showLoupe: Bool { didSet { d.set(showLoupe, forKey: "showLoupe") } }
    @Published var snapToWindows: Bool { didSet { d.set(snapToWindows, forKey: "snapToWindows") } }

    private init() {
        var s = Shortcut.defaults
        if let data = d.data(forKey: "shortcuts"),
           let saved = try? JSONDecoder().decode([String: Shortcut].self, from: data) {
            for (k, v) in saved { if let a = ShotAction(rawValue: k) { s[a] = v } }
        }
        shortcuts = s
        autoSaveEnabled = d.bool(forKey: "autoSaveEnabled")
        autoSaveFolder = d.url(forKey: "autoSaveFolder")
        format = ImageFormat(rawValue: d.string(forKey: "format") ?? "") ?? .png
        downscaleTo1x = d.bool(forKey: "downscaleTo1x")
        playSound = d.bool(forKey: "playSound")
        showLoupe = d.bool(forKey: "showLoupe")
        snapToWindows = d.bool(forKey: "snapToWindows")
    }

    func shortcut(_ a: ShotAction) -> Shortcut { shortcuts[a] ?? Shortcut.defaults[a]! }

    func resetShortcuts() { shortcuts = Shortcut.defaults }

    private func saveShortcuts() {
        let raw = Dictionary(uniqueKeysWithValues: shortcuts.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(raw) { d.set(data, forKey: "shortcuts") }
    }
}

import AppKit
import ServiceManagement
import SwiftUI

struct PreferencesView: View {
    @ObservedObject var prefs = Prefs.shared
    @StateObject private var login = LoginState()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Section("Shortcuts") {
                    ForEach(ShotAction.allCases) { action in
                        Row(action.title) {
                            ShortcutRecorder(shortcut: Binding(
                                get: { prefs.shortcut(action) },
                                set: { prefs.shortcuts[action] = $0 }
                            ))
                            .frame(width: 124, height: 26)
                        }
                    }
                    HStack {
                        Spacer()
                        Button("Reset to defaults") { prefs.resetShortcuts() }
                            .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(UI.mute)
                    }
                }

                Section("Output") {
                    Row("Format") {
                        Picker("", selection: $prefs.format) {
                            ForEach(ImageFormat.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).frame(width: 130).labelsHidden()
                    }
                    Row("Downscale Retina to 1×", detail: "Smaller files and clipboard images for sharing") {
                        Toggle("", isOn: $prefs.downscaleTo1x).toggleStyle(.switch).labelsHidden()
                    }
                    Row("Also save a copy to a folder", detail: prefs.autoSaveFolder?.abbreviatedPath ?? "Off by default. Nothing is saved otherwise") {
                        HStack(spacing: 8) {
                            Button("Choose…") { chooseFolder() }
                            Toggle("", isOn: $prefs.autoSaveEnabled).toggleStyle(.switch).labelsHidden()
                                .disabled(prefs.autoSaveFolder == nil)
                        }
                    }
                }

                Section("General") {
                    Row("Launch at login") {
                        Toggle("", isOn: Binding(get: { login.enabled }, set: { login.set($0) })).toggleStyle(.switch).labelsHidden()
                    }
                    Row("Pixel loupe while selecting") {
                        Toggle("", isOn: $prefs.showLoupe).toggleStyle(.switch).labelsHidden()
                    }
                    Row("Snap to windows on hover") {
                        Toggle("", isOn: $prefs.snapToWindows).toggleStyle(.switch).labelsHidden()
                    }
                    Row("Shutter sound") {
                        Toggle("", isOn: $prefs.playSound).toggleStyle(.switch).labelsHidden()
                    }
                }

                HStack {
                    Text("Shot 2.0 · Made by Rishabh Pandya").font(.system(size: 11.5)).foregroundStyle(UI.mute)
                    Spacer()
                }
            }
            .padding(24)
        }
        .frame(width: 520, height: 540)
        .background(UI.canvas)
        .environment(\.colorScheme, .dark)
    }

    private func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "Choose"
        if p.runModal() == .OK, let url = p.url {
            prefs.autoSaveFolder = url
            prefs.autoSaveEnabled = true
        }
    }
}

private struct PrefSection<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(UI.mute)
            VStack(spacing: 0) { content }
                .padding(.horizontal, 14).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(UI.surface))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(UI.hairline, lineWidth: 1))
        }
    }
}

private struct Row<Trailing: View>: View {
    let title: String
    var detail: String?
    let trailing: Trailing
    init(_ title: String, detail: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.detail = detail; self.trailing = trailing()
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(UI.ink)
                if let detail { Text(detail).font(.system(size: 11.5)).foregroundStyle(UI.mute).lineLimit(1).truncationMode(.middle) }
            }
            Spacer()
            trailing
        }
        .padding(.vertical, 9)
    }
}

final class LoginState: ObservableObject {
    @Published var enabled = SMAppService.mainApp.status == .enabled
    func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { NSSound.beep() }
        enabled = SMAppService.mainApp.status == .enabled
    }
}

extension URL {
    var abbreviatedPath: String { (path as NSString).abbreviatingWithTildeInPath }
}

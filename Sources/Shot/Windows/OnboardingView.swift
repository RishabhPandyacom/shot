import AppKit
import SwiftUI

struct OnboardingView: View {
    var onFinish: () -> Void
    @StateObject private var state = OnboardingState()

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 76, height: 76).padding(.top, 34)
            Text("Welcome to Shot")
                .font(.system(size: 22, weight: .semibold)).foregroundStyle(UI.ink).padding(.top, 14)
            Text("Capture, annotate, paste. Nothing is saved unless you say so.")
                .font(.system(size: 13)).foregroundStyle(UI.mute).padding(.top, 4)

            VStack(spacing: 10) {
                stepRow(symbol: "lock.shield", title: "Allow Screen Recording",
                        detail: state.granted ? "Access granted" : "macOS requires this for any app that takes screenshots.",
                        done: state.granted) {
                    if state.granted {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(hex: 0x59d499))
                    } else {
                        Button("Open Settings") { state.requestAccess() }.buttonStyle(PrimaryButton())
                    }
                }
                stepRow(symbol: "arrow.clockwise", title: "Restart Shot once",
                        detail: "macOS applies the new permission after a relaunch.", done: false) {
                    Button("Restart") { state.relaunch() }
                        .buttonStyle(SecondaryButton()).disabled(!state.granted)
                }
                stepRow(symbol: "keyboard", title: "Try it",
                        detail: "Press \(Prefs.shared.shortcut(.region).glyphs) to capture a region or click a window.", done: false) {
                    EmptyView()
                }
            }
            .padding(.horizontal, 28).padding(.top, 26)

            Spacer()
            HStack {
                Text("Lives in the menu bar").font(.system(size: 11.5)).foregroundStyle(UI.mute)
                Spacer()
                Button("Done", action: onFinish).buttonStyle(PrimaryButton())
            }
            .padding(.horizontal, 28).padding(.bottom, 22)
        }
        .frame(width: 500, height: 470)
        .background(UI.canvas)
        .environment(\.colorScheme, .dark)
    }

    private func stepRow<T: View>(symbol: String, title: String, detail: String, done: Bool, @ViewBuilder trailing: () -> T) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium)).foregroundStyle(UI.body)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(UI.card))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .medium)).foregroundStyle(UI.ink)
                Text(detail).font(.system(size: 12)).foregroundStyle(UI.mute)
            }
            Spacer()
            trailing()
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(UI.surface))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(UI.hairline, lineWidth: 1))
    }
}

struct PrimaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium)).foregroundStyle(.black)
            .padding(.horizontal, 12).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(configuration.isPressed ? 0.85 : 1)))
    }
}

struct SecondaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium)).foregroundStyle(enabled ? UI.ink : UI.mute.opacity(0.5))
            .padding(.horizontal, 12).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(configuration.isPressed ? UI.card : UI.elevated))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(UI.hairlineStrong, lineWidth: 1))
    }
}

final class OnboardingState: ObservableObject {
    @Published var granted = CGPreflightScreenCaptureAccess()
    private var timer: Timer?

    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.granted = CGPreflightScreenCaptureAccess()
        }
    }
    deinit { timer?.invalidate() }

    func requestAccess() {
        CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func relaunch() {
        let url = Bundle.main.bundleURL
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-n", url.path]
        try? task.run()
        NSApp.terminate(nil)
    }
}

import SwiftUI

struct ShortcutDiagnosticsView: View {
    let keyboard: KeyboardSwitcher
    let language: AppLanguage
    @State private var monitor: AnyObject?
    @State private var probe: CommandHotkey?

    var body: some View {
        Section("Shortcut Diagnostics") {
            HStack {
                if monitor == nil {
                    Button("Check Shortcut…", systemImage: "keyboard") { check() }
                } else {
                    Button("Cancel") { stop() }
                    Text("Press a Key").foregroundStyle(.secondary)
                }
                Spacer()
                if let probe {
                    Text(verbatim: probe.displayName).monospaced()
                    Button("Clear", systemImage: "xmark.circle") { self.probe = nil }
                        .labelStyle(.iconOnly).help("Clear")
                }
            }
            if let probe {
                results(probe)
            } else {
                Text("Check one shortcut in MacBeyond. Nothing is saved or executed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onDisappear {
            stop()
            probe = nil
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
        ) { _ in
            stop()
            probe = nil
        }
    }

    @ViewBuilder private func results(_ key: CommandHotkey) -> some View {
        let preferences = PreferencesStore.shared.current
        let matches = ShortcutDiagnostics.matches(key, in: preferences)
        if matches.isEmpty {
            Label("Not assigned in MacBeyond", systemImage: "minus.circle").foregroundStyle(
                .secondary)
        } else if ShortcutDiagnostics.conflict(matches, in: preferences) {
            SettingsStatus(title: "Shortcut Already in Use", isPositive: false)
        }
        ForEach(matches) { match in
            VStack(alignment: .leading, spacing: 4) {
                let blockedFn =
                    match.id == "layout" && key.keyCode == 63 && keyboard.fnAssigned == true
                let reasons = match.missing(
                    access: keyboard.guideHasAccessibility, monitoring: keyboard.canListen)
                let ready = reasons.isEmpty && !blockedFn
                Label(
                    language.text(match.title),
                    systemImage: ready ? "checkmark.circle" : "exclamationmark.triangle"
                )
                .foregroundStyle(ready ? Color.primary : Color.orange)
                Text(language.text(match.scope.rawValue)).font(.caption).foregroundStyle(.secondary)
                if let detail = match.detail {
                    Text(
                        verbatim: match.scope == .paste
                            ? language.text("Exceptions") + " · " + detail : detail
                    )
                    .font(.caption).textSelection(.enabled)
                }
                ForEach(reasons, id: \.self) { Text(language.text($0)).foregroundStyle(.orange) }
                if blockedFn {
                    Text("Set the Fn / Globe key to Do Nothing in macOS Keyboard settings.")
                }
            }
        }
    }

    private func check() {
        guard !ShortcutRecorder.isRecording else {
            NSSound.beep()
            return
        }
        probe = nil
        keyboard.cancelGuide()
        monitor = ShortcutRecorder.capture(.diagnostic) { key in
            stop()
            probe = key
        }
    }

    private func stop() {
        ShortcutRecorder.stop(monitor)
        monitor = nil
    }
}

import ApplicationServices
import ServiceManagement
import SwiftUI

struct GeneralSettings: View {
    private var preferences: Preferences { PreferencesStore.shared.current }
    private var language: AppLanguage { preferences.language ?? .system }
    private var maximize: Bool { preferences.maximizeGreenButton ?? false }
    private var protect: Bool { preferences.protectQuit ?? false }
    @State private var trusted = AXIsProcessTrusted()
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var error: String?

    var body: some View {
        Form {
            Section("Startup") {
                Toggle(
                    isOn: Binding(
                        get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                        set: setLogin
                    )
                ) {
                    Label("Launch at Login", systemImage: "power")
                }
                .toggleStyle(.switch)
                if loginStatus == .requiresApproval {
                    Button("Open Login Items", systemImage: "arrow.up.right.square") {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                }
            }
            Section("Window and Quit Behavior") {
                Toggle(
                    "Maximize with Green Button",
                    isOn: Binding(
                        get: { maximize },
                        set: { enabled in
                            savePreference { $0.maximizeGreenButton = enabled }
                        }))
                Toggle(
                    "Press ⌘Q Twice to Quit",
                    isOn: Binding(
                        get: { protect },
                        set: { enabled in
                            savePreference { $0.protectQuit = enabled }
                        }))
                Text("Press ⌘Q twice within one second in the same app.")
                    .font(.caption).foregroundStyle(.secondary)
                if (maximize || protect) && !trusted {
                    Button("Request Accessibility Access") {
                        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                        trusted = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
                    }
                }
            }
            Section("Language") {
                Picker(
                    "Interface Language", selection: Binding(get: { language }, set: setLanguage)
                ) {
                    Text("System Language").tag(AppLanguage.system)
                    Text(verbatim: "English").tag(AppLanguage.english)
                    Text(verbatim: "Русский").tag(AppLanguage.russian)
                    Text(verbatim: "Українська").tag(AppLanguage.ukrainian)
                }
            }
            Section("Appearance") {
                Picker(selection: Binding(get: { preferences.theme ?? .system }, set: setTheme)) {
                    ForEach(SettingsTheme.allCases, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                } label: {
                    Label("Theme", systemImage: "circle.lefthalf.filled")
                }
                Toggle(isOn: Binding(get: { preferences.liquidGlass ?? true }, set: setGlass)) {
                    Label("Liquid Glass", systemImage: "sparkle")
                }
                .toggleStyle(.switch)
            }
            if let error { SettingsError(message: error) }
        }
        .formStyle(.grouped)
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            trusted = AXIsProcessTrusted()
        }
        .onAppear { loginStatus = SMAppService.mainApp.status }
    }

    private func setLanguage(_ selection: AppLanguage) {
        savePreference { $0.language = selection }
    }
    private func setTheme(_ selection: SettingsTheme) { savePreference { $0.theme = selection } }
    private func setGlass(_ enabled: Bool) { savePreference { $0.liquidGlass = enabled } }

    private func savePreference(_ update: (inout Preferences) -> Void) {
        do {
            try PreferencesStore.shared.update { value in
                let protected = value.protectQuit == true
                update(&value)
                if !protected && value.protectQuit == true && value.quitConflict {
                    throw HotkeyError.conflict
                }
            }
            error = nil
        } catch is HotkeyError {
            error = language.text(
                "Command-Q is already assigned. Remove the shortcut before enabling quit protection."
            )
        } catch {
            ErrorLog.record("Save general settings", error)
            self.error = error.localizedDescription
        }
    }

    private func setLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            error = nil
        } catch {
            ErrorLog.record("Set launch at login", error)
            self.error = error.localizedDescription
        }
        loginStatus = SMAppService.mainApp.status
    }
}

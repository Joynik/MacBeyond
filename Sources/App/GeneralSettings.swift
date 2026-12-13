import ApplicationServices
import ServiceManagement
import SwiftUI

struct GeneralSettings: View {
    @Binding var language: AppLanguage
    @Binding var theme: SettingsTheme
    @Binding var liquidGlass: Bool
    @State private var maximize = Preferences.load().maximizeGreenButton ?? false
    @State private var protect = Preferences.load().protectQuit ?? false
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
                            if savePreference({ $0.maximizeGreenButton = enabled }) {
                                maximize = enabled
                            }
                        }))
                Toggle(
                    "Press ⌘Q Twice to Quit",
                    isOn: Binding(
                        get: { protect },
                        set: { enabled in
                            if savePreference({ $0.protectQuit = enabled }) { protect = enabled }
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
                Picker(selection: Binding(get: { theme }, set: setTheme)) {
                    ForEach(SettingsTheme.allCases, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                } label: {
                    Label("Theme", systemImage: "circle.lefthalf.filled")
                }
                Toggle(isOn: Binding(get: { liquidGlass }, set: setGlass)) {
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
        if savePreference({ $0.language = selection }) { language = selection }
    }

    private func setTheme(_ selection: SettingsTheme) {
        if savePreference({ $0.theme = selection }) { theme = selection }
    }

    private func setGlass(_ enabled: Bool) {
        if savePreference({ $0.liquidGlass = enabled }) { liquidGlass = enabled }
    }

    private func savePreference(_ update: (inout Preferences) -> Void) -> Bool {
        var preferences = Preferences.load()
        update(&preferences)
        do {
            try preferences.save()
            error = nil
            return true
        } catch {
            ErrorLog.record("Save MacBeyondApp settings", error)
            self.error = error.localizedDescription
            return false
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

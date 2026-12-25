import ApplicationServices
import SwiftUI

struct KeyboardSettings: View {
    let switcher: KeyboardSwitcher
    let language: AppLanguage
    @State private var monitor: AnyObject?
    @State private var recordingGuide = false
    @State private var draftDelay: Int?
    @State private var editingDelay = false
    @State private var saveError: String?

    var body: some View {
        Form {
            Section("Switch Keyboard Layouts") {
                Picker(
                    "Layout Switching Mode",
                    selection: Binding(
                        get: { switcher.preferences.mode },
                        set: { changeMode($0) }
                    )
                ) {
                    Text("macOS — Additional Layouts").tag(KeyboardPreferences.Mode.system)
                    Text("MacBeyond — Selected Layouts").tag(KeyboardPreferences.Mode.macBeyond)
                }
                .pickerStyle(.radioGroup)
                .disabled(switcher.extraLayouts.busy)
                if switcher.preferences.mode == .macBeyond {
                    shortcut
                    if switcher.preferences.keyCode == 63 {
                        if switcher.handlesFn {
                            Label("MacBeyond switches layouts with Fn", systemImage: "keyboard")
                        } else if switcher.fnAssigned != false {
                            Label(
                                "Set the Fn / Globe key to Do Nothing in macOS Keyboard settings.",
                                systemImage: "info.circle"
                            )
                            .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Picker("Press Type", selection: preference(\.gesture)) {
                        Text("Short Press").tag(KeyboardGesture.tap)
                        Text("Long Press").tag(KeyboardGesture.hold)
                        Text("Double Press").tag(KeyboardGesture.doubleTap)
                    }
                } else if switcher.fnSwitchesLayouts {
                    Label("macOS switches layouts with Fn", systemImage: "keyboard")
                }
                Button("Open Keyboard Settings") { openKeyboardSettings() }
            }
            if switcher.preferences.mode == .system {
                ExtraLayoutSettings(switcher: switcher, save: save)
            } else {
                Section("Language Indicator") {
                    LanguageBadgeSettings(switcher: switcher, save: save)
                    let hidden = Binding(
                        get: { switcher.systemIndicatorHidden },
                        set: { value in
                            guard switcher.preferences.mode == .macBeyond else { return }
                            save { $0.hideSystemBadge = value }
                        })
                    Toggle("Hide macOS Language Indicator", isOn: hidden)
                    Text("Applies to all apps. You may need to log out and back in.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                OrderedLayoutSettings(switcher: switcher, save: save)
                Section("Shortcut Status") { status }
            }
            TypingSettings(switcher: switcher, language: language)
            guideSection
            if switcher.indicatorUpdateFailed {
                SettingsError(message: language.text("Could Not Change macOS Language Indicator"))
            }
            if let saveError {
                SettingsError(message: saveError)
            }
        }
        .formStyle(.grouped)
        .onAppear { switcher.refresh() }
        .onDisappear {
            stopRecording()
            commitDelay()
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
        ) { _ in stopRecording() }
    }

    private var shortcut: some View {
        LabeledContent("Shortcut") {
            if monitor != nil && !recordingGuide {
                Button("Cancel", action: stopRecording)
                Text("Press a shortcut with a modifier key.")
            } else {
                Menu {
                    Button("No Key") { changeMode(.system, clear: true) }
                    Divider()
                    Button("Fn / Globe") { setShortcut(63) }
                    Button("Left Option") { setShortcut(58) }
                    Button("Right Option") { setShortcut(61) }
                    Divider()
                    Button("Record Shortcut…") { recordShortcut(forGuide: false) }
                } label: {
                    Text(shortcutTitle)
                }
            }
        }
    }

    private var shortcutTitle: String {
        let preferences = switcher.preferences
        switch preferences.keyCode {
        case KeyboardPreferences.noKey: return language.text("No Key")
        case 63: return language.text("Fn / Globe")
        case 58: return language.text("Left Option")
        case 61: return language.text("Right Option")
        default:
            return shortcutName(preferences.keyCode, preferences.modifiers, preferences.keyLabel)
        }
    }

    private func shortcutName(_ code: Int, _ rawFlags: Int, _ label: String?) -> String {
        CommandHotkey(keyCode: code, modifiers: rawFlags, label: label ?? "#\(code)").displayName
    }

    @ViewBuilder
    private var status: some View {
        if !switcher.canListen {
            SettingsStatus(title: "Input Monitoring Required", isPositive: false)
            Button("Request Input Monitoring") { switcher.requestAccess() }
            Button("Open Input Monitoring Settings") {
                openSettings("com.apple.preference.security?Privacy_ListenEvent")
            }
        }
        let available = switcher.sources.map(\.id)
        if switcher.preferences.nextSource(after: nil, available: available) == nil {
            SettingsStatus(title: "Select at least two available input sources", isPositive: false)
        } else if switcher.selectionFailed {
            SettingsStatus(title: "Could Not Switch Input Source", isPositive: false)
        } else if switcher.shouldListen && switcher.listening {
            SettingsStatus(title: "Shortcut Listening", isPositive: true)
        } else if switcher.shouldListen {
            SettingsStatus(title: "Could Not Start Keyboard Monitoring", isPositive: false)
        }
    }

    private func changeMode(_ mode: KeyboardPreferences.Mode, clear: Bool = false) {
        guard mode != switcher.preferences.mode, !switcher.extraLayouts.busy else { return }
        stopRecording()
        save {
            $0.switchMode(
                toMacBeyond: mode == .macBeyond, systemHidden: switcher.systemIndicatorHidden)
            if clear { $0.clearShortcut() }
        }
    }

    private func openKeyboardSettings() {
        openSettings("com.apple.Keyboard-Settings.extension")
    }

    private func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:" + pane) {
            NSWorkspace.shared.open(url)
        }
    }

    private func preference<Value>(_ key: WritableKeyPath<KeyboardPreferences, Value>) -> Binding<
        Value
    > {
        Binding(
            get: { switcher.preferences[keyPath: key] },
            set: { value in save { $0[keyPath: key] = value } }
        )
    }

    private func setShortcut(_ code: Int, modifiers: Int = 0, label: String? = nil) {
        save {
            $0.keyCode = code
            $0.modifiers = modifiers
            $0.keyLabel = label
        }
    }

    private func recordShortcut(forGuide: Bool) {
        stopRecording()
        recordingGuide = forGuide
        guard !ShortcutRecorder.isRecording else { return }
        switcher.cancelGuide()
        monitor = ShortcutRecorder.capture(.modified) { shortcut in
            stopRecording()
            guard let shortcut else { return }
            if forGuide {
                saveGuide {
                    $0.keyCode = shortcut.keyCode
                    $0.keyLabel = shortcut.label
                    $0.modifiers = shortcut.modifiers
                }
            } else {
                setShortcut(shortcut.keyCode, modifiers: shortcut.modifiers, label: shortcut.label)
            }
        }
    }

    private func stopRecording() {
        ShortcutRecorder.stop(monitor)
        monitor = nil
    }

    private func save(_ update: (inout KeyboardPreferences) -> Void) {
        saveSection(
            \.keyboard, default: KeyboardPreferences(), update: update)
    }

    private func saveSection<Value>(
        _ key: WritableKeyPath<Preferences, Value?>, default fallback: Value,
        update: (inout Value) -> Void
    ) {
        do {
            var value = fallback
            try PreferencesStore.shared.update(checkShortcuts: true) { preferences in
                value = preferences[keyPath: key] ?? fallback
                update(&value)
                preferences[keyPath: key] = value
            }
            saveError = nil
        } catch is HotkeyError {
            saveError = language.text("Shortcut Already in Use")
        } catch {
            ErrorLog.record("Save KeyboardSettings settings", error)
            saveError = error.localizedDescription
        }
    }

}

extension KeyboardSettings {
    private var guideSection: some View {
        Section("Shortcut Guide") {
            Toggle(isOn: guidePreference(\.enabled)) {
                Label("Show App Shortcuts", systemImage: "list.bullet.rectangle")
            }
            if monitor != nil && recordingGuide {
                LabeledContent("Activation Key") {
                    Button("Cancel", action: stopRecording)
                    Text("Press a shortcut with a modifier key.")
                }
            } else {
                guideKeyPicker
            }
            if switcher.guidePreferences.keyCode == nil {
                Picker("Key Side", selection: guidePreference(\.side)) {
                    Text("Left").tag(GuideSide.left)
                    Text("Right").tag(GuideSide.right)
                    Text("Either Side").tag(GuideSide.either)
                }
            }
            LabeledContent("Hold Duration") {
                Slider(
                    value: Binding(
                        get: { Double(draftDelay ?? switcher.guidePreferences.delay) },
                        set: { value in
                            draftDelay = Int(value)
                            if !editingDelay { commitDelay() }
                        }),
                    in: 200...1500, step: 50,
                    onEditingChanged: { editing in
                        editingDelay = editing
                        if !editing { commitDelay() }
                    }
                )
                .accessibilityLabel(Text("Hold Duration"))
                .frame(maxWidth: 140)
                Text("\(draftDelay ?? switcher.guidePreferences.delay) ms")
                    .monospacedDigit()
                    .frame(minWidth: 60, alignment: .trailing)
            }
            Picker(
                "Close Shortcut Guide",
                selection: Binding(
                    get: { switcher.guidePreferences.dismissalMode },
                    set: { mode in saveGuide { $0.dismissal = mode } })
            ) {
                Text("When the Key Is Released").tag(ShortcutGuideDismissal.keyRelease)
                Text("When Focus Is Lost").tag(ShortcutGuideDismissal.focusLoss)
            }
            if switcher.guidePreferences.enabled && !switcher.guideHasAccessibility {
                SettingsStatus(
                    title: "Accessibility Required for Shortcut Guide", isPositive: false)
                accessibilityButton
            }
        }
    }

    private func commitDelay() {
        guard let draftDelay else { return }
        self.draftDelay = nil
        if draftDelay != switcher.guidePreferences.delay {
            saveGuide { $0.holdMilliseconds = draftDelay }
        }
    }

    private var guideKeyPicker: some View {
        LabeledContent("Activation Key") {
            Menu {
                ForEach(GuideModifier.allCases, id: \.self) { modifier in
                    Button(modifier.title) {
                        saveGuide {
                            $0.modifier = modifier
                            $0.keyCode = nil
                            $0.keyLabel = nil
                            $0.modifiers = nil
                        }
                    }
                }
                Divider()
                Button("Record Shortcut…") { recordShortcut(forGuide: true) }
            } label: {
                let preferences = switcher.guidePreferences
                if let code = preferences.keyCode {
                    Text(shortcutName(code, preferences.modifiers ?? 0, preferences.keyLabel))
                } else {
                    Text(preferences.modifier.title)
                }
            }
        }
    }

    private func guidePreference<Value>(
        _ key: WritableKeyPath<ShortcutGuidePreferences, Value>
    ) -> Binding<Value> {
        Binding(
            get: { switcher.guidePreferences[keyPath: key] },
            set: { value in saveGuide { $0[keyPath: key] = value } }
        )
    }

    private func saveGuide(_ update: (inout ShortcutGuidePreferences) -> Void) {
        saveSection(
            \.shortcutGuide, default: ShortcutGuidePreferences(), update: update)
    }

}

extension KeyboardSettings {
    private var accessibilityButton: some View {
        Button("Request Accessibility Access") {
            let options =
                [
                    kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
                ] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            switcher.refresh()
        }
    }
}

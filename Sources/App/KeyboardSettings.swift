import ApplicationServices
import SwiftUI

struct KeyboardSettings: View {
    let switcher: KeyboardSwitcher
    let language: AppLanguage
    @State private var monitor: Any?
    @State private var recordingGuide = false
    @State private var saveError: String?

    var body: some View {
        Form {
            Section("Switch Keyboard Layouts") {
                Toggle(isOn: preference(\.enabled)) {
                    Label("Switch Keyboard Layouts", systemImage: "keyboard")
                }
                shortcut
                Picker("Press Type", selection: preference(\.gesture)) {
                    Text("Short Press").tag(KeyboardGesture.tap)
                    Text("Long Press").tag(KeyboardGesture.hold)
                    Text("Double Press").tag(KeyboardGesture.doubleTap)
                }
            }
            Section("Input Sources") {
                Text("Choose at least two input sources in switching order.")
                    .foregroundStyle(.secondary)
                if switcher.sources.isEmpty {
                    Text("No selectable input sources").foregroundStyle(.secondary)
                }
                ForEach(switcher.sources) { source in
                    let index = switcher.preferences.sourceIDs.firstIndex(of: source.id)
                    HStack {
                        Toggle(
                            isOn: Binding(
                                get: { index != nil },
                                set: { selected in
                                    save { preferences in
                                        preferences.sourceIDs.removeAll { $0 == source.id }
                                        if selected { preferences.sourceIDs.append(source.id) }
                                    }
                                }
                            )
                        ) {
                            Text(source.name)
                        }
                        .toggleStyle(.checkbox)
                        Spacer()
                        if let index {
                            Text(verbatim: "\(index + 1)")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 22, height: 22)
                                .background(
                                    Color.accentColor.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 5)
                                )
                                .help("Switching Order")
                                .accessibilityLabel(Text("Switching Order"))
                                .accessibilityValue(Text(verbatim: "\(index + 1)"))
                        }
                    }
                    .frame(minHeight: 22)
                }
                Button("Open Keyboard Settings") { openKeyboardSettings() }
            }
            guideSection
            Section("Shortcut Status") {
                status
            }
            if let saveError {
                SettingsError(message: saveError)
            }
        }
        .formStyle(.grouped)
        .onAppear { switcher.refresh() }
        .onDisappear { stopRecording() }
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
        case 63: return language.text("Fn / Globe")
        case 58: return language.text("Left Option")
        case 61: return language.text("Right Option")
        default:
            return shortcutName(preferences.keyCode, preferences.modifiers, preferences.keyLabel)
        }
    }

    private func shortcutName(_ code: Int, _ rawFlags: Int, _ label: String?) -> String {
        let flags = NSEvent.ModifierFlags(rawValue: UInt(clamping: rawFlags))
        return GuideModifier.allCases.filter { flags.contains($0.flag) }.map(\.symbol).joined()
            + (label ?? "#\(code)")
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
        if switcher.preferences.keyCode == 63 {
            if switcher.fnAssigned == true {
                SettingsStatus(title: "macOS has an action assigned to Fn", isPositive: false)
                Text("Set the Fn / Globe key to Do Nothing in macOS Keyboard settings.")
                Button("Open Keyboard Settings") { openKeyboardSettings() }
            } else if switcher.fnAssigned == nil {
                Label(
                    "Check the Fn assignment in macOS Keyboard settings",
                    systemImage: "questionmark.circle")
            }
        }
        let available = switcher.sources.map(\.id)
        if switcher.preferences.nextSource(after: nil, available: available) == nil {
            SettingsStatus(title: "Select at least two available input sources", isPositive: false)
        } else if switcher.selectionFailed {
            SettingsStatus(title: "Could Not Switch Input Source", isPositive: false)
        } else if switcher.listening {
            SettingsStatus(title: "Shortcut Listening", isPositive: true)
        } else if switcher.shouldListen {
            SettingsStatus(title: "Could Not Start Keyboard Monitoring", isPositive: false)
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
        switcher.isRecordingShortcut = true
        switcher.cancelGuide()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(KeyboardSwitcher.shortcutModifiers)
            if event.keyCode == 53 && flags.isEmpty {
                stopRecording()
            } else if !flags.isEmpty {
                let label = event.charactersIgnoringModifiers?.uppercased()
                if forGuide {
                    saveGuide {
                        $0.keyCode = Int(event.keyCode)
                        $0.keyLabel = label
                        $0.modifiers = Int(flags.rawValue)
                    }
                } else {
                    setShortcut(Int(event.keyCode), modifiers: Int(flags.rawValue), label: label)
                }
                stopRecording()
            }
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        switcher.isRecordingShortcut = false
    }

    private func save(_ update: (inout KeyboardPreferences) -> Void) {
        var preferences = Preferences.load()
        var keyboard = preferences.keyboard ?? KeyboardPreferences()
        update(&keyboard)
        preferences.keyboard = keyboard
        guard !preferences.hasShortcutConflict() else {
            saveError = language.text("Shortcut Already in Use")
            return
        }
        do {
            try preferences.save()
            switcher.configure(keyboard)
            saveError = nil
        } catch {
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
                        get: { Double(switcher.guidePreferences.delay) },
                        set: { value in saveGuide { $0.holdMilliseconds = Int(value) } }),
                    in: 200...1500, step: 50
                )
                .accessibilityLabel(Text("Hold Duration"))
                .frame(maxWidth: 140)
                Text("\(switcher.guidePreferences.delay) ms")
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
        var preferences = Preferences.load()
        var guide = preferences.shortcutGuide ?? ShortcutGuidePreferences()
        update(&guide)
        preferences.shortcutGuide = guide
        guard !preferences.hasShortcutConflict() else {
            saveError = language.text("Shortcut Already in Use")
            return
        }
        do {
            try preferences.save()
            switcher.configureGuide(guide)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }

}

extension GuideModifier {
    fileprivate var title: LocalizedStringKey {
        switch self {
        case .control: "⌃ Control"
        case .option: "⌥ Option"
        case .shift: "⇧ Shift"
        case .command: "⌘ Command"
        }
    }
}

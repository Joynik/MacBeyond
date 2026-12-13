import SwiftUI

struct KeyField: View {
    static var isRecording = false
    let shortcut: CommandHotkey?
    var allowSingle = false
    let change: (CommandHotkey?) -> Void
    @State private var monitor: Any?

    var body: some View {
        HStack {
            if monitor != nil {
                Button("Cancel") { stop() }
                Text("Press a Key").foregroundStyle(.secondary)
            } else {
                if let shortcut {
                    Text(name(shortcut)).monospaced()
                    Button("Remove Shortcut", systemImage: "xmark.circle") { change(nil) }
                        .labelStyle(.iconOnly)
                }
                Button("Record Shortcut…", systemImage: "record.circle") { record() }
            }
        }.onDisappear { stop() }
            .onReceive(
                NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            ) { _ in stop() }
    }

    private func name(_ key: CommandHotkey) -> String {
        let flags = NSEvent.ModifierFlags(rawValue: UInt(clamping: key.modifiers))
        return GuideModifier.allCases.filter { flags.contains($0.flag) }.map(\.symbol).joined()
            + key.label
    }

    private func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            Self.isRecording = false
        }
        monitor = nil
    }

    private func record() {
        stop()
        guard !Self.isRecording else { return }
        Self.isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(KeyboardSwitcher.shortcutModifiers)
            if event.keyCode == 53 && flags.isEmpty {
                stop()
                return nil
            }
            guard allowSingle || !flags.isDisjoint(with: [.control, .option, .command]) else {
                NSSound.beep()
                return nil
            }
            let value = event.charactersIgnoringModifiers?.uppercased() ?? ""
            let label =
                event.specialKey.map { key in
                    let number = Int(key.rawValue) - Int(NSEvent.SpecialKey.f1.rawValue) + 1
                    return (1...35).contains(number) ? "F\(number)" : "#\(event.keyCode)"
                } ?? value
            change(
                CommandHotkey(
                    keyCode: Int(event.keyCode), modifiers: Int(flags.rawValue), label: label))
            stop()
            return nil
        }
    }
}

struct TypingSettings: View {
    let switcher: KeyboardSwitcher
    let language: AppLanguage
    @State private var options = Preferences.load().typingOptions
    @State private var error: String?

    var body: some View {
        Section("App Layouts") {
            Toggle("Choose a Layout per Application", isOn: binding(\.rulesEnabled))
            ForEach(options.rules) { rule in
                HStack {
                    AppTitle(id: rule.id)
                    Spacer()
                    Picker(
                        "Input Sources",
                        selection: Binding(
                            get: { rule.layout },
                            set: { value in
                                save { settings in
                                    if let index = settings.rules.firstIndex(where: {
                                        $0.id == rule.id
                                    }) {
                                        settings.rules[index].layout = value
                                    }
                                }
                            })
                    ) {
                        Text("Last Used").tag("")
                        let available = switcher.sources.map(\.id)
                        if !rule.layout.isEmpty && !available.contains(rule.layout) {
                            Text(rule.layout).tag(rule.layout)
                        }
                        ForEach(switcher.sources) { source in Text(source.name).tag(source.id) }
                    }.labelsHidden().frame(maxWidth: 180)
                    Button("Remove", systemImage: "minus.circle") {
                        save { $0.rules.removeAll { $0.id == rule.id } }
                    }.labelStyle(.iconOnly)
                }
            }
            Button("Add Application…", systemImage: "plus") {
                guard let id = ChoicePanel.pick(), !options.rules.contains(where: { $0.id == id })
                else { return }
                save { $0.rules.append(LayoutRule(id: id, layout: "")) }
            }
            Text("Works in both layout modes. Unavailable layouts are skipped.").font(.caption)
                .foregroundStyle(.secondary)
        }
        Section("Paste Without Formatting") {
            Toggle("Enable Text Paste Shortcuts", isOn: binding(\.pasteEnabled))
            if options.pasteEnabled {
                Picker("Paste with ⌘V", selection: binding(\.plainDefault)) {
                    Text("Original Formatting").tag(false)
                    Text("Plain Text").tag(true)
                }
                LabeledContent(options.plainDefault ? "Original Formatting" : "Plain Text") {
                    KeyField(shortcut: options.pasteKey) { value in save { $0.alternate = value } }
                }
                Text("Exceptions").font(.headline)
                ForEach(options.excluded, id: \.self) { id in
                    HStack {
                        AppTitle(id: id)
                        Spacer()
                        Button("Remove", systemImage: "minus.circle") {
                            save { $0.excluded.removeAll { $0 == id } }
                        }.labelStyle(.iconOnly)
                    }
                }
                Button("Add Exception…", systemImage: "plus") {
                    guard let id = ChoicePanel.pick(), !options.excluded.contains(id) else {
                        return
                    }
                    save { $0.excluded.append(id) }
                }
                Text("Hotkeys Require Accessibility").font(.caption).foregroundStyle(.secondary)
            }
        }
        if let error { SettingsError(message: error) }
    }

    private func binding(_ key: WritableKeyPath<TypingOptions, Bool>) -> Binding<Bool> {
        Binding(get: { options[keyPath: key] }, set: { value in save { $0[keyPath: key] = value } })
    }

    private func save(_ update: (inout TypingOptions) -> Void) {
        var preferences = Preferences.load()
        update(&preferences.typingOptions)
        guard !preferences.hasShortcutConflict() else {
            error = language.text("Shortcut Already in Use")
            return
        }
        do {
            try preferences.save()
            options = preferences.typingOptions
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

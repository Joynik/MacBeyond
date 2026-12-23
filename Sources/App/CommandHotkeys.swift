import AppKit
import ApplicationServices
import SwiftUI

struct HotkeyCommand: Identifiable {
    var quickAction: QuickAction?
    var finderAction: FinderMenuAction?

    var id: String {
        if let quickAction { return "quick." + quickAction.id }
        return "finder." + (finderAction?.rawValue ?? "")
    }

    var title: String { quickAction?.rawValue ?? finderAction?.title ?? "" }
    var icon: String { quickAction?.icon() ?? finderAction?.icon ?? "keyboard" }

    static let quick = QuickAction.groups.flatMap { $0.1 }.map { Self(quickAction: $0) }
    static let finder = FinderMenuAction.allCases.filter {
        ![.create, .tools, .openWith, .hashes, .pathAs].contains($0)
    }.map {
        Self(finderAction: $0)
    }
    static let all = quick + finder
}

@MainActor @Observable
final class CommandHotkeys {
    private(set) var assignments: [String: CommandHotkey] = [:]
    private(set) var favorites: [FavoriteFolder] = []
    private var index = [ShortcutKey: HotkeyCommand]()
    private var observer: NSObjectProtocol?

    init() {
        refresh(PreferencesStore.shared.current)
        observer = NotificationCenter.default.addObserver(
            forName: Preferences.didSave, object: nil, queue: .main
        ) { [weak self] note in
            guard let preferences = note.object as? Preferences else { return }
            MainActor.assumeIsolated { self?.refresh(preferences) }
        }
    }

    func refresh(_ preferences: Preferences) {
        favorites = preferences.finderOptions.activeFavorites
        assignments = preferences.commandHotkeys ?? [:]
        index.removeAll(keepingCapacity: true)
        for command in HotkeyCommand.all {
            if let action = command.finderAction, !preferences.shows(action) { continue }
            guard let shortcut = assignments[command.id] else { continue }
            let key = ShortcutKey(shortcut)
            if index[key] == nil { index[key] = command }
        }
    }

    func command(for event: CGEvent, keyboard: KeyboardSwitcher) -> HotkeyCommand? {
        let mask = KeyboardSwitcher.shortcutModifiers.rawValue
        let flags = Int(event.flags.rawValue & UInt64(mask))
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        guard let command = index[ShortcutKey(code: code, flags: flags)],
            let shortcut = assignments[command.id],
            !shortcut.conflicts(with: keyboard.preferences, guide: keyboard.guidePreferences)
        else { return nil }
        return command
    }

    func set(_ shortcut: CommandHotkey?, for command: HotkeyCommand) throws {
        try PreferencesStore.shared.update { preferences in
            var updated = preferences.commandHotkeys ?? [:]
            if let shortcut, conflicts(shortcut, with: command, preferences: preferences) {
                throw HotkeyError.conflict
            }
            updated[command.id] = shortcut
            preferences.commandHotkeys = updated
        }
    }

    private func conflicts(
        _ shortcut: CommandHotkey, with command: HotkeyCommand, preferences: Preferences
    ) -> Bool {
        let key = shortcut.keyCode
        let flags = shortcut.modifiers
        if preferences.conflictsWithExtra(shortcut) { return true }
        if shortcut.conflicts(with: preferences.keyboard, guide: preferences.shortcutGuide) {
            return true
        }
        // Leave Finder’s native paste and MacBeyond’s cut-and-paste shortcut available.
        if key == 9, flags == Int(NSEvent.ModifierFlags.command.rawValue) { return true }
        return HotkeyCommand.all.contains {
            $0.id != command.id
                && preferences.commandHotkeys?[$0.id]?
                    .matches(keyCode: key, modifiers: flags) == true
        }
    }
}

struct CommandHotkeySettings: View {
    let hotkeys: CommandHotkeys
    let keyboard: KeyboardSwitcher
    let language: AppLanguage
    @State private var recording: String?
    @State private var monitor: AnyObject?
    @State private var error: String?

    var body: some View {
        Form {
            if !keyboard.guideHasAccessibility {
                Section {
                    Text("Hotkeys Require Accessibility")
                        .foregroundStyle(.secondary)
                    Button("Request Accessibility Access") {
                        _ = AXIsProcessTrustedWithOptions(
                            ["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                    }
                }
            }
            Section("Quick Actions") {
                ForEach(HotkeyCommand.quick) { row($0) }
            }
            Section("Finder") {
                Text("Finder Hotkeys Help").foregroundStyle(.secondary)
                ForEach(HotkeyCommand.finder) { row($0) }
            }
            if let error { SettingsError(message: error) }
        }
        .formStyle(.grouped)
        .onDisappear { stopRecording() }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
        ) { _ in
            stopRecording()
        }
    }

    private func row(_ command: HotkeyCommand) -> some View {
        HStack {
            Label(LocalizedStringKey(command.title), systemImage: command.icon)
            Spacer()
            if let shortcut = hotkeys.assignments[command.id], recording != command.id {
                Text(verbatim: shortcut.displayName).monospaced()
            }
            if recording == command.id {
                Button("Cancel") { stopRecording() }
                Text("Press a shortcut with a modifier key.").foregroundStyle(.secondary)
            } else {
                Button("Record Shortcut…", systemImage: "record.circle") { record(command) }
                    .labelStyle(.iconOnly)
                    .help("Record Shortcut…")
            }
            if hotkeys.assignments[command.id] != nil {
                Button("Remove Shortcut", systemImage: "xmark.circle") {
                    if recording == command.id { stopRecording() }
                    save(nil, for: command)
                }
                .labelStyle(.iconOnly)
                .help("Remove Shortcut")
            }
        }
    }

    private func record(_ command: HotkeyCommand) {
        stopRecording()
        error = nil
        guard !ShortcutRecorder.isRecording else { return }
        keyboard.cancelGuide()
        monitor = ShortcutRecorder.start { event in
            let flags = event.modifierFlags.intersection(KeyboardSwitcher.shortcutModifiers)
            if event.keyCode == 53 && flags.isEmpty {
                stopRecording()
            } else if !flags.isDisjoint(with: [.control, .option, .command]) {
                let key = Int(event.keyCode)
                let shortcut = CommandHotkey(
                    keyCode: key, modifiers: Int(flags.rawValue),
                    label: event.charactersIgnoringModifiers?.uppercased() ?? "#\(key)")
                save(shortcut, for: command)
                stopRecording()
            }
            return nil
        }
        if monitor != nil { recording = command.id }
    }

    private func stopRecording() {
        ShortcutRecorder.stop(monitor)
        monitor = nil
        recording = nil
    }

    private func save(_ shortcut: CommandHotkey?, for command: HotkeyCommand) {
        do {
            try hotkeys.set(shortcut, for: command)
            error = nil
        } catch is HotkeyError {
            error = language.text("Shortcut Already in Use")
        } catch {
            ErrorLog.record("Save CommandHotkeys settings", error)
            self.error = error.localizedDescription
        }
    }
}

extension CommandHotkey {
    var displayName: String {
        let flags = NSEvent.ModifierFlags(rawValue: UInt(clamping: modifiers))
        return GuideModifier.allCases.filter { flags.contains($0.flag) }.map(\.symbol).joined()
            + label
    }
}

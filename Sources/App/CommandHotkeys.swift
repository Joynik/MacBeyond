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
    private var visible = Set<FinderMenuAction>()
    private var observer: NSObjectProtocol?

    init() {
        refresh(Preferences.load())
        observer = NotificationCenter.default.addObserver(
            forName: Preferences.didSave, object: nil, queue: .main
        ) { [weak self] note in
            guard let preferences = note.object as? Preferences else { return }
            MainActor.assumeIsolated { self?.refresh(preferences) }
        }
    }

    private func refresh(_ preferences: Preferences) {
        favorites = preferences.finderOptions.activeFavorites
        assignments = preferences.commandHotkeys ?? [:]
        visible = Set(FinderMenuAction.allCases.filter { preferences.shows($0) })
    }

    func command(for event: CGEvent, keyboard: KeyboardSwitcher) -> HotkeyCommand? {
        let mask = KeyboardSwitcher.shortcutModifiers.rawValue
        let flags = Int(event.flags.rawValue & UInt64(mask))
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        return HotkeyCommand.all.first { command in
            if let action = command.finderAction, !visible.contains(action) { return false }
            guard let shortcut = assignments[command.id],
                shortcut.matches(keyCode: code, modifiers: flags)
            else { return false }
            return !shortcut.conflicts(with: keyboard.preferences, guide: keyboard.guidePreferences)
        }
    }

    func set(_ shortcut: CommandHotkey?, for command: HotkeyCommand) throws {
        var preferences = Preferences.load()
        var updated = preferences.commandHotkeys ?? [:]
        if let shortcut, conflicts(shortcut, with: command, preferences: preferences) {
            throw HotkeyError.conflict
        }
        updated[command.id] = shortcut
        preferences.commandHotkeys = updated
        try preferences.save()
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

enum HotkeyError: Error {
    case conflict
}

struct CommandHotkeySettings: View {
    let hotkeys: CommandHotkeys
    let keyboard: KeyboardSwitcher
    let language: AppLanguage
    @State private var recording: String?
    @State private var monitor: Any?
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
    }

    private func row(_ command: HotkeyCommand) -> some View {
        HStack {
            Label(LocalizedStringKey(command.title), systemImage: command.icon)
            Spacer()
            if let shortcut = hotkeys.assignments[command.id], recording != command.id {
                Text(verbatim: shortcutText(shortcut)).monospaced()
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
        recording = command.id
        keyboard.isRecordingShortcut = true
        keyboard.cancelGuide()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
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
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        keyboard.isRecordingShortcut = false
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

    private func shortcutText(_ shortcut: CommandHotkey) -> String {
        let flags = NSEvent.ModifierFlags(rawValue: UInt(clamping: shortcut.modifiers))
        return GuideModifier.allCases.filter { flags.contains($0.flag) }.map(\.symbol).joined()
            + shortcut.label
    }
}

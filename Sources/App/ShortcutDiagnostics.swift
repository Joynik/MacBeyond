import Foundation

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
    static let finder = FinderMenuAction.shortcutActions.map {
        Self(finderAction: $0)
    }
    static let all = quick + finder
}

struct ShortcutDiagnostics: Identifiable {
    enum Scope: String {
        case global = "All Applications"
        case finder = "Finder"
        case paste = "Text fields outside MacBeyond"
    }

    let id: String
    let title: String
    let scope: Scope
    var disabled = false
    var input = false
    var accessibility = true
    var detail: String?

    func missing(access: Bool, monitoring: Bool) -> [String] {
        var reasons: [String] = []
        if disabled { reasons.append("Command disabled") }
        if accessibility && !access { reasons.append("Hotkeys Require Accessibility") }
        if input && !monitoring { reasons.append("Input Monitoring Required") }
        return reasons
    }

    static func matches(_ shortcut: CommandHotkey, in prefs: Preferences) -> [Self] {
        func hits(_ key: CommandHotkey?) -> Bool {
            key?.matches(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers) == true
        }
        var matches: [Self] = []
        if prefs.protectQuit == true && shortcut.matches(keyCode: 12, modifiers: 1 << 20) {
            matches.append(Self(id: "quit", title: "Press ⌘Q Twice to Quit", scope: .global))
        }
        for command in HotkeyCommand.all where hits(prefs.commandHotkeys?[command.id]) {
            let disabled = command.finderAction.map { !prefs.shows($0) } ?? false
            matches.append(
                Self(
                    id: command.id, title: command.title,
                    scope: command.finderAction == nil ? .global : .finder, disabled: disabled))
        }
        let finder = prefs.finderOptions
        if hits(finder.rename) {
            matches.append(Self(id: "rename", title: "Rename", scope: .finder))
        }
        if finder.openOnReturn && shortcut.matches(keyCode: 36, modifiers: 0) {
            matches.append(
                Self(id: "return", title: "Open Files and Folders with Return", scope: .finder))
        }
        for folder in finder.activeFavorites where hits(folder.shortcut) {
            matches.append(
                Self(id: folder.id, title: "Favorite Folders", scope: .global, detail: folder.id))
        }
        matches += paste(shortcut, in: prefs)
        matches += gestures(shortcut, in: prefs)
        return matches
    }

    private static func paste(_ key: CommandHotkey, in prefs: Preferences) -> [Self] {
        var matches: [Self] = []
        let regular = key.matches(keyCode: 9, modifiers: 1 << 20)
        if regular && prefs.shows(.cut) {
            matches.append(Self(id: "pasteCut", title: "Paste Cut Item", scope: .finder))
        }
        if regular && prefs.pasteAsFile == true {
            matches.append(
                Self(
                    id: "pasteFile", title: "Paste Text or Images as Files with ⌘V",
                    scope: .finder))
        }
        let typing = prefs.typingOptions
        if let plain = typing.plainPaste(key: key.keyCode, flags: key.modifiers, app: "") {
            let title = plain ? "Plain Text" : "Original Formatting"
            let detail = typing.excluded.isEmpty ? nil : typing.excluded.joined(separator: ", ")
            matches.append(Self(id: "paste", title: title, scope: .paste, detail: detail))
        }
        return matches
    }

    static func conflict(_ matches: [Self], in prefs: Preferences) -> Bool {
        let active = matches.filter { !$0.disabled }
        guard active.count > 1 else { return false }
        // Finder transfers and text paste are mutually exclusive for one clipboard.
        if active.allSatisfy({ ["paste", "pasteCut", "pasteFile"].contains($0.id) }) {
            return false
        }
        return !active.allSatisfy { $0.input } || prefs.layoutGuideConflict
    }

    private static func gestures(_ key: CommandHotkey, in prefs: Preferences) -> [Self] {
        var matches: [Self] = []
        let keyboard = prefs.keyboard ?? KeyboardPreferences()
        let layout = key.matches(keyCode: keyboard.keyCode, modifiers: keyboard.modifiers)
        if keyboard.enabled && layout {
            matches.append(
                Self(
                    id: "layout", title: "Switch Keyboard Layouts", scope: .global, input: true,
                    accessibility: false))
        }
        let guide = prefs.shortcutGuide ?? ShortcutGuidePreferences()
        let flags = guide.keyCode == nil ? 0 : (guide.modifiers ?? 0)
        if guide.enabled && guide.accepts(key.keyCode) && key.modifiers == flags {
            matches.append(Self(id: "guide", title: "Shortcut Guide", scope: .global, input: true))
        }
        return matches
    }
}

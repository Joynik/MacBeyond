import Foundation

struct LayoutRule: Codable, Identifiable {
    var id: String
    var layout: String
}

struct TypingOptions: Codable {
    var rulesEnabled = false
    var rules: [LayoutRule] = []
    var pasteEnabled = false
    var plainDefault = false
    var alternate: CommandHotkey?
    var excluded: [String] = []

    var pasteKey: CommandHotkey {
        alternate ?? CommandHotkey(keyCode: 9, modifiers: (1 << 20) | (1 << 17), label: "V")
    }

    func plainPaste(key: Int, flags: Int, app: String) -> Bool? {
        guard pasteEnabled, !excluded.contains(app) else { return nil }
        if key == 9 && flags == 1 << 20 { return plainDefault ? true : nil }
        guard pasteKey.matches(keyCode: key, modifiers: flags) else { return nil }
        return !plainDefault
    }
}

extension Preferences {
    var typingOptions: TypingOptions {
        get { typing ?? TypingOptions() }
        set { typing = newValue }
    }

    var extraShortcuts: [CommandHotkey] {
        var keys = finderOptions.activeFavorites.compactMap(\.shortcut)
        if let rename = finderOptions.rename { keys.append(rename) }
        if typingOptions.pasteEnabled { keys.append(typingOptions.pasteKey) }
        return keys
    }

    func conflictsWithExtra(_ shortcut: CommandHotkey) -> Bool {
        extraShortcuts.contains { shortcut.matches(keyCode: $0.keyCode, modifiers: $0.modifiers) }
    }

    var quitConflict: Bool {
        let quit = CommandHotkey(keyCode: 12, modifiers: 1 << 20, label: "Q")
        return conflictsWithExtra(quit) || quit.conflicts(with: keyboard, guide: shortcutGuide)
            || commandHotkeys?.values.contains {
                $0.matches(keyCode: quit.keyCode, modifiers: quit.modifiers)
            } == true
    }

    var extraConflict: Bool {
        let keys = extraShortcuts
        for (index, key) in keys.enumerated() {
            if key.matches(keyCode: 9, modifiers: 1 << 20) { return true }
            if key.matches(keyCode: 36, modifiers: 0) { return true }
            if key.conflicts(with: keyboard, guide: shortcutGuide) { return true }
            let matches = { (other: CommandHotkey) in
                key.matches(keyCode: other.keyCode, modifiers: other.modifiers)
            }
            if keys.prefix(index).contains(where: matches) { return true }
            if commandHotkeys?.values.contains(where: matches) == true { return true }
        }
        return false
    }
}

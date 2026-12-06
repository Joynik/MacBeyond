import ApplicationServices
import Carbon.HIToolbox

struct MenuShortcut: Sendable {
    let title: String
    let path: [String]
    let key: String
    let symbols: String
    let enabled: Bool

}

struct MenuShortcutGroup: Sendable {
    let title: String
    var shortcuts: [MenuShortcut]
}

enum MenuShortcuts {
    static func read(pid: pid_t) -> [MenuShortcutGroup] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        guard let value = attribute(app, kAXMenuBarAttribute),
            CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return [] }
        let menu = Unmanaged<AXUIElement>.fromOpaque(Unmanaged.passUnretained(value).toOpaque())
            .takeUnretainedValue()
        return children(menu).enumerated().compactMap { index, item in
            guard !Task.isCancelled, let title = attribute(item, kAXTitleAttribute) as? String
            else { return nil }
            guard index != 0 || title != "Apple" else { return nil }
            let shortcuts = collect(item, path: [], depth: 0)
            return shortcuts.isEmpty ? nil : MenuShortcutGroup(title: title, shortcuts: shortcuts)
        }
    }

    private static func collect(
        _ item: AXUIElement, path: [String], depth: Int
    ) -> [MenuShortcut] {
        guard depth < 16, !Task.isCancelled else { return [] }
        let title = attribute(item, kAXTitleAttribute) as? String ?? ""
        let role = attribute(item, kAXRoleAttribute) as? String
        if role == kAXMenuItemRole, !title.isEmpty, let key = keyEquivalent(item) {
            let modifiers = attribute(item, kAXMenuItemCmdModifiersAttribute) as? Int ?? 0
            let enabled = attribute(item, kAXEnabledAttribute) as? Bool ?? true
            return [
                MenuShortcut(
                    title: title, path: path, key: key, symbols: decode(modifiers),
                    enabled: enabled)
            ]
        }

        let nextPath = role == kAXMenuItemRole && !title.isEmpty ? path + [title] : path
        return children(item).flatMap { collect($0, path: nextPath, depth: depth + 1) }
    }

    private static func decode(_ flags: Int) -> String {
        let flagsByModifier: [(Int, GuideModifier)] =
            [(1 << 2, .control), (1 << 1, .option)] + [(1 << 0, .shift)]
        var result = flagsByModifier.filter { flags & $0.0 != 0 }.map(\.1)
        if flags & (1 << 3) == 0 { result.append(.command) }
        // Accessibility uses bit 4 for the Globe modifier in system window shortcuts.
        let globe = flags & (1 << 4) != 0 ? "🌐︎" : ""
        return result.map(\.symbol).joined() + globe
    }

    private static func keyEquivalent(_ item: AXUIElement) -> String? {
        let character = attribute(item, kAXMenuItemCmdCharAttribute) as? String
        if let character, isPrintable(character) {
            return character == " " ? "␣" : character.uppercased()
        }
        guard let code = attribute(item, kAXMenuItemCmdVirtualKeyAttribute) as? Int else {
            return nil
        }
        return specialKey(code)
    }

    private static func isPrintable(_ character: String) -> Bool {
        guard let value = character.unicodeScalars.first?.value else { return false }
        return value >= 32 && value != 127 && value != 0xFFFF && !(0xF700...0xF8FF).contains(value)
    }

    private static func specialKey(_ code: Int) -> String? {
        (editingKeys[code] ?? navigationKeys[code])
            ?? functionKeys.firstIndex(of: code).map { "F\($0 + 1)" }
    }

    private static let editingKeys =
        [kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "␣", kVK_Delete: "⌫"]
        .merging([kVK_ForwardDelete: "⌦", kVK_Escape: "⎋", kVK_ANSI_KeypadEnter: "⌤"]) { first, _ in
            first
        }

    private static let navigationKeys =
        [kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓"]
        .merging([kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟"]) { first, _ in
            first
        }

    private static let functionKeys =
        [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6]
        + [kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]
        + [kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]

    private static func children(_ item: AXUIElement) -> [AXUIElement] {
        attribute(item, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func attribute(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, name as CFString, &value) == .success else {
            return nil
        }
        return value
    }
}

import AppKit

@MainActor
enum ShortcutRecorder {
    private static var active: AnyObject?
    static var isRecording: Bool { active != nil }

    static func start(
        mask: NSEvent.EventTypeMask = .keyDown, _ handler: @escaping (NSEvent) -> NSEvent?
    ) -> AnyObject? {
        guard active == nil,
            let token = NSEvent.addLocalMonitorForEvents(
                matching: mask, handler: handler)
        else { return nil }
        active = token as AnyObject
        return active
    }

    enum Policy {
        case command, modified, single, diagnostic

        func accepts(_ flags: NSEvent.ModifierFlags) -> Bool {
            switch self {
            case .command: !flags.isDisjoint(with: [.command, .control, .option])
            case .modified: !flags.isEmpty
            case .single, .diagnostic: true
            }
        }
    }

    static let modifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    static func capture(
        _ policy: Policy, finish: @escaping (CommandHotkey?) -> Void
    ) -> AnyObject? {
        let mask: NSEvent.EventTypeMask =
            policy == .diagnostic ? [.keyDown, .flagsChanged] : .keyDown
        var held: Int?
        return start(mask: mask) { event in
            let flags = event.modifierFlags.intersection(modifiers)
            let code = Int(event.keyCode)
            if event.type == .flagsChanged {
                if let modifier = GuideModifier.allCases.first(where: {
                    $0.left == code || $0.right == code
                }) {
                    if held == code && flags.isEmpty {
                        finish(CommandHotkey(keyCode: code, modifiers: 0, label: modifier.symbol))
                    } else {
                        held = code
                    }
                } else if code == 63 {
                    if held == code && !event.modifierFlags.contains(.function) {
                        finish(CommandHotkey(keyCode: code, modifiers: 0, label: "Fn"))
                    } else {
                        held = code
                    }
                }
                return event
            }
            if code == 53 && flags.isEmpty {
                finish(nil)
                return nil
            }
            guard !event.isARepeat, policy.accepts(flags) else {
                NSSound.beep()
                return nil
            }
            let label = keyLabel(event)
            finish(CommandHotkey(keyCode: code, modifiers: Int(flags.rawValue), label: label))
            return nil
        }
    }

    private static func keyLabel(_ event: NSEvent) -> String {
        let symbols: [UInt16: String] = [36: "↩", 48: "⇥", 49: "␣", 51: "⌫", 53: "⎋"]
        let arrows: [UInt16: String] = [123: "←", 124: "→", 125: "↓", 126: "↑"]
        if let symbol = symbols[event.keyCode] ?? arrows[event.keyCode] { return symbol }
        if let key = event.specialKey {
            let number = Int(key.rawValue) - Int(NSEvent.SpecialKey.f1.rawValue) + 1
            if (1...35).contains(number) { return "F\(number)" }
        }
        return event.charactersIgnoringModifiers?.uppercased() ?? "#\(event.keyCode)"
    }

    static func stop(_ token: AnyObject?) {
        guard let token, token === active else { return }
        NSEvent.removeMonitor(token)
        active = nil
    }
}

struct ShortcutKey: Hashable {
    let code: Int
    let flags: Int
}

extension ShortcutKey {
    init(_ shortcut: CommandHotkey) {
        self.init(code: shortcut.keyCode, flags: shortcut.modifiers)
    }
}

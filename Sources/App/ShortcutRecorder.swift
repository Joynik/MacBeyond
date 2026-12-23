import AppKit

@MainActor
enum ShortcutRecorder {
    private static var active: AnyObject?
    static var isRecording: Bool { active != nil }

    static func start(_ handler: @escaping (NSEvent) -> NSEvent?) -> AnyObject? {
        guard active == nil,
            let token = NSEvent.addLocalMonitorForEvents(
                matching: .keyDown, handler: handler)
        else { return nil }
        active = token as AnyObject
        return active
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

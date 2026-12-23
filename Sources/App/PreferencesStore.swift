import AppKit

enum HotkeyError: Error {
    case conflict
}

@MainActor @Observable
final class PreferencesStore {
    static let shared = PreferencesStore()
    private(set) var current: Preferences
    private let directory: URL

    init(directory: URL = Preferences.directory) {
        self.directory = directory
        current = Preferences.load(from: directory)
    }

    func reload() {
        current = Preferences.load(from: directory)
    }

    @discardableResult
    func update(
        checkShortcuts: Bool = false,
        _ change: (inout Preferences) throws -> Void
    ) throws -> Preferences {
        // Preserve external edits when saving a single section.
        var next = Preferences.load(from: directory)
        try change(&next)
        if checkShortcuts && next.hasShortcutConflict() { throw HotkeyError.conflict }
        try next.save(to: directory)
        current = next
        return next
    }
}

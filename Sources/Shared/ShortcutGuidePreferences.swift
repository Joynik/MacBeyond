import Foundation

enum GuideModifier: String, CaseIterable, Codable {
    case control, option, shift, command

    var symbol: String {
        switch self {
        case .control: "⌃"
        case .option: "⌥"
        case .shift: "⇧"
        case .command: "⌘"
        }
    }

    var left: Int {
        switch self {
        case .control: 59
        case .option: 58
        case .shift: 56
        case .command: 55
        }
    }

    var right: Int {
        switch self {
        case .control: 62
        case .option: 61
        case .shift: 60
        case .command: 54
        }
    }
}

enum GuideSide: String, CaseIterable, Codable {
    case left, right, either
}

enum ShortcutGuideDismissal: String, Codable {
    case keyRelease, focusLoss
}

struct ShortcutGuidePreferences: Codable, Equatable {
    var enabled = false
    var modifier = GuideModifier.command
    var side = GuideSide.right
    var keyCode: Int?
    var keyLabel: String?
    var modifiers: Int?
    var holdMilliseconds = 500
    var dismissal: ShortcutGuideDismissal?

    var dismissalMode: ShortcutGuideDismissal { dismissal ?? .keyRelease }

    var delay: Int { min(max(holdMilliseconds, 200), 1500) }

    func accepts(_ code: Int) -> Bool {
        if let keyCode { return keyCode == code }
        return (side != .right && code == modifier.left)
            || (side != .left && code == modifier.right)
    }
}

struct ShortcutGuideHold {
    enum Action: Equatable {
        case arm, dismiss, none
    }

    private(set) var heldKey: Int?
    private(set) var isShowing = false

    mutating func press(_ code: Int, matches: Bool) -> Action {
        if isShowing { return .none }
        if let heldKey {
            return heldKey == code ? .none : cancel()
        }
        guard matches else { return .none }
        heldKey = code
        return .arm
    }

    mutating func release(_ code: Int, requiredModifiersHeld: Bool = true) -> Action {
        guard heldKey == code || (!requiredModifiersHeld && heldKey != nil) else { return .none }
        return cancel()
    }

    mutating func show() -> Bool {
        guard heldKey != nil else { return false }
        isShowing = true
        return true
    }

    mutating func cancel() -> Action {
        guard heldKey != nil else { return .none }
        self = Self()
        return .dismiss
    }
}

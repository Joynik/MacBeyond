import Foundation

enum KeyboardGesture: String, CaseIterable, Codable {
    case tap, hold, doubleTap
}

struct KeyboardPreferences: Codable, Equatable {
    enum Mode: Hashable {
        case system, macBeyond
    }

    var mode: Mode { enabled ? .macBeyond : .system }
    var activeLayoutIDs: [String] { mode == .system ? extraLayoutIDs ?? [] : [] }
    var hidesSystemBadge: Bool { mode == .macBeyond && hideSystemBadge == true }

    static let noKey = -1
    var hasShortcut: Bool { keyCode != Self.noKey }

    mutating func clearShortcut() {
        enabled = false
        keyCode = Self.noKey
        keyLabel = nil
        modifiers = 0
    }

    var enabled = false
    var sourceIDs: [String] = []
    var extraLayoutIDs: [String]?
    var activateExtraLayout: Bool?
    var keyCode = 63
    var keyLabel: String?
    var hideSystemBadge: Bool?
    var showLanguageBadge: Bool?
    var showsBadge: Bool { mode == .macBeyond && showLanguageBadge == true }

    mutating func switchMode(toMacBeyond active: Bool, systemHidden: Bool) {
        if enabled && !active { hideSystemBadge = systemHidden }
        enabled = active
        if active && !hasShortcut { keyCode = 63 }
    }

    var badgeTransparency: Int?
    var badgeSizePercent: Int?
    var badgeDurationMilliseconds: Int?
    var sizePercent: Int { min(200, max(50, badgeSizePercent ?? 100)) }
    var badgeScale: Double { Double(sizePercent) / 100 }
    var displayMilliseconds: Int { min(3000, max(250, badgeDurationMilliseconds ?? 800)) }
    var holdMilliseconds: Int { displayMilliseconds - 150 }
    var transparencyPercent: Int { min(80, max(0, badgeTransparency ?? 30)) }
    var badgeOpacity: Double { 1 - Double(transparencyPercent) / 100 }

    var modifiers = 0
    var gesture = KeyboardGesture.tap

    func nextSource(after id: String?, pending: String? = nil, available: [String]) -> String? {
        var selected: [String] = []
        for id in sourceIDs where available.contains(id) && !selected.contains(id) {
            selected.append(id)
        }
        guard selected.count >= 2 else { return nil }
        guard let current = pending ?? id, let index = selected.firstIndex(of: current) else {
            return selected.first
        }
        return selected[(index + 1) % selected.count]
    }
}

struct KeyboardPress {
    static let holdMilliseconds = 450
    private var began: UInt64?
    private var previousTap: UInt64?

    mutating func start(at time: UInt64) {
        if began == nil { began = time }
    }

    mutating func cancel() {
        self = Self()
    }

    mutating func release(at time: UInt64, gesture: KeyboardGesture) -> Bool {
        guard let began else { return false }
        self.began = nil
        guard time >= began else {
            cancel()
            return false
        }
        let held = time - began >= UInt64(Self.holdMilliseconds) * 1_000_000
        switch gesture {
        case .tap: return !held
        case .hold: return held
        case .doubleTap:
            let matches =
                !held && previousTap.map { began >= $0 && began - $0 <= 300_000_000 } == true
            previousTap = held || matches ? nil : time
            return matches
        }
    }
}

struct QuitProtection {
    private var first: (pid: pid_t, time: UInt64)?

    mutating func allowsQuit(pid: pid_t, time: UInt64, repeated: Bool) -> Bool {
        guard !repeated else { return false }
        if let first, first.pid == pid, time > first.time, time - first.time <= 1_000_000_000 {
            self.first = nil
            return true
        }
        first = (pid, time)
        return false
    }
}

import Foundation

enum KeyboardGesture: String, CaseIterable, Codable {
    case tap, hold, doubleTap
}

struct KeyboardPreferences: Codable, Equatable {
    var enabled = false
    var sourceIDs: [String] = []
    var keyCode = 63
    var keyLabel: String?

    var modifiers = 0
    var gesture = KeyboardGesture.tap

    func nextSource(after current: String?, available: [String]) -> String? {
        var selected: [String] = []
        for id in sourceIDs where available.contains(id) && !selected.contains(id) {
            selected.append(id)
        }
        guard selected.count >= 2 else { return nil }
        guard let current, let index = selected.firstIndex(of: current) else {
            return selected.first
        }
        return selected[(index + 1) % selected.count]
    }
}

struct KeyboardPress {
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
        let held = time - began >= 450_000_000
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

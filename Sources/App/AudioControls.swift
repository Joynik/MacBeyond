import Foundation

enum AudioControls {
    static func elements(count: UInt32, available: (UInt32) -> Bool) -> [UInt32] {
        if available(0) { return [0] }
        guard count > 0, (1...count).allSatisfy(available) else { return [] }
        return Array(1...count)
    }

    @MainActor
    static func apply<Value>(
        original: [Value], target: [Value], write: (Int, Value) throws -> Void,
        verify: ([Value]) async throws -> Void
    ) async throws {
        guard original.count == target.count else { throw QuickActionError.failed }
        var changed = 0
        do {
            for (index, value) in target.enumerated() {
                try write(index, value)
                changed += 1
            }
            try await verify(target)
        } catch {
            for index in (0..<changed).reversed() {
                do { try write(index, original[index]) } catch {
                    ErrorLog.record("Restore audio channel", error)
                }
            }
            throw error
        }
    }
}

struct VolumeBackup {
    let defaults: UserDefaults
    private let key: String

    init(uid: String, input: Bool, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        key = "audio.volume.\(input ? "input" : "output").\(uid)"
    }

    func save(_ values: [Float]) {
        defaults.set(values, forKey: key)
    }

    func load(count: Int) -> [Float]? {
        guard let values = defaults.array(forKey: key) as? [NSNumber],
            values.count == count, values.allSatisfy({ (0...1).contains($0.floatValue) })
        else { return nil }
        return values.map(\.floatValue)
    }

    func clear() { defaults.removeObject(forKey: key) }
}

extension VolumeBackup {
    @MainActor
    func toggle(
        levels: [Float], write: (Int, Float) throws -> Void,
        verify: ([Float]) async throws -> Void
    ) async throws {
        let restoring = levels.allSatisfy { $0 == 0 }
        let target: [Float]
        if restoring {
            guard let stored = load(count: levels.count) else { throw QuickActionError.unavailable }
            target = stored
        } else {
            if !defaults.bool(forKey: key + ".recover") || load(count: levels.count) == nil {
                save(levels)
            }
            defaults.set(true, forKey: key + ".recover")
            target = Array(repeating: 0, count: levels.count)
        }
        do {
            try await AudioControls.apply(
                original: levels, target: target, write: write, verify: verify)
        } catch {
            defaults.set(true, forKey: key + ".recover")
            throw error
        }
        defaults.removeObject(forKey: key + ".recover")
        if restoring { clear() }
    }

    static func matches(_ actual: [Float], target: [Float]) -> Bool {
        actual.count == target.count
            && zip(actual, target).allSatisfy { level, expected in
                expected == 0 ? level == 0 : level > 0 && abs(level - expected) <= 0.01
            }
    }
}

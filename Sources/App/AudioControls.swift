import Foundation

enum AudioControls {
    static func elements(count: UInt32, available: (UInt32) -> Bool) -> [UInt32] {
        if available(0) { return [0] }
        guard count > 0, (1...count).allSatisfy(available) else { return [] }
        return Array(1...count)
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

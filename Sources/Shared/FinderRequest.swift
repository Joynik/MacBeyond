import Foundation

struct FinderRequest: Codable {
    var presetID: String?
    var terminal: FinderTerminal?
    var copyPath: Bool?
    var itemCommand: FinderItemCommand?
    let folder: URL

    static let directory = Preferences.supportDirectory.appending(
        path: "Requests", directoryHint: .isDirectory)

    func enqueue() throws {
        let name = UUID().uuidString + ".json"
        let location = Self.directory.appending(path: name)
        try JSONEncoder().encode(self).write(to: location, options: .atomic)
    }
}

enum FinderTerminal: String, CaseIterable, Codable {
    case warp
    case rex
    case cmux
    case macOS

    var name: String {
        switch self {
        case .warp: "Warp"
        case .rex: "Rex"
        case .cmux: "cmux"
        case .macOS: "Terminal (macOS)"
        }
    }

    var bundleID: String {
        switch self {
        case .warp: "dev.warp.Warp-Stable"
        case .rex: "com.superlogical.rex"
        case .cmux: "com.cmuxterm.app"
        case .macOS: "com.apple.Terminal"
        }
    }
}

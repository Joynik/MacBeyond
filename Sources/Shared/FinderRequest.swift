import Foundation

struct FinderRequest: Codable {
    var presetID: String?
    var terminal: FinderTerminal?
    var copyPath: Bool?
    var format: FileFormat?
    var applicationID: String?
    var toggleHidden: Bool?
    var itemCommand: FinderItemCommand?
    var additionalItems: [URL]?
    var clipboardRevision: Int?
    let folder: URL

    var targets: [URL] { [folder] + (additionalItems ?? []) }
    private static let maximumSize = 4 * 1024 * 1024

    static let directory = Preferences.supportDirectory.appending(
        path: "Requests", directoryHint: .isDirectory)

    func enqueue() throws -> URL {
        let name = UUID().uuidString + ".json"
        let location = Self.directory.appending(path: name)
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.maximumSize else { throw CocoaError(.fileReadTooLarge) }
        try FileManager.default.createDirectory(
            at: Self.directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try data.write(to: location, options: .atomic)
        return location
    }

    static func readWithRetry(_ read: () throws -> Self?) async throws -> Self? {
        for attempt in 0...2 {
            do {
                return try read()
            } catch {
                if (error as? CocoaError)?.code == .fileReadNoSuchFile { return nil }
                if attempt == 2 { throw error }
                try await Task.sleep(for: .milliseconds(150))
            }
        }
        return nil
    }

    static func consume(_ file: URL, now: Date = Date()) throws -> Self? {
        let info = try file.resourceValues(
            forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
        guard info.isRegularFile == true else { return nil }
        guard let size = info.fileSize, let modified = info.contentModificationDate else {
            throw CocoaError(.fileReadUnknown)
        }
        var request: Self?
        if size <= maximumSize, (0...60).contains(now.timeIntervalSince(modified)) {
            let data = try Data(contentsOf: file)
            request = try? JSONDecoder().decode(Self.self, from: data)
        }
        try FileManager.default.removeItem(at: file)
        return request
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

// Finder copies tags across processes. Never reuse one for a different action.
struct FinderMenuTags {
    private var next = 0
    private var values = [Int: String]()
    private var previous = [Int: String]()

    mutating func beginMenu() {
        previous = values
        values = [:]
    }

    mutating func add(_ token: String) -> Int {
        next += 1
        values[next] = token
        return next
    }

    subscript(tag: Int) -> String? { values[tag] ?? previous[tag] }
}

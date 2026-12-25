import AppKit

enum FileFormat: String, CaseIterable, Codable, Sendable {
    case full, shell, git, home, fileURL, markdown
    case sha256 = "copySHA256"
    case md5, sha1, sha224, sha384, sha512, crc32
    case shaThree256 = "sha3_256"
    case shaThree512 = "sha3_512"

    static let paths: [Self] = [.full, .shell, .git, .home, .fileURL, .markdown]
    static var hashes: [Self] { allCases.filter { !$0.isPath } }
    var isPath: Bool { Self.paths.contains(self) }

    var title: String {
        switch self {
        case .full: "Full Path"
        case .shell: "Path for Terminal"
        case .git: "Relative to Git Repository"
        case .home: "Relative to Home Folder"
        case .fileURL: "File URL"
        case .markdown: "Markdown Link"
        case .sha256: "SHA-256"
        case .md5: "MD5"
        case .sha1: "SHA-1"
        case .sha224: "SHA-224"
        case .sha384: "SHA-384"
        case .sha512: "SHA-512"
        case .shaThree256: "SHA3-256"
        case .shaThree512: "SHA3-512"
        case .crc32: "CRC32"
        }
    }

    func path(_ url: URL, home: URL = Preferences.accountHome) -> String? {
        let file = url.standardizedFileURL
        let path = file.path
        switch self {
        case .full: return path
        case .shell: return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        case .fileURL: return file.absoluteString
        case .markdown:
            let name = file.lastPathComponent.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(
                    of: "]", with: "\\]")
            let link = file.absoluteString.replacingOccurrences(of: "(", with: "%28")
                .replacingOccurrences(of: ")", with: "%29")
            return "[\(name)](\(link))"
        case .home:
            let base = home.standardizedFileURL.path
            guard path == base || path.hasPrefix(base + "/") else { return nil }
            return "~" + path.dropFirst(base.count)
        case .git:
            var cache = GitPathCache()
            return cache.path(file)
        default: return nil
        }
    }
}

struct GitPathCache {
    private var roots: [String: String] = [:]
    private var misses = Set<String>()

    mutating func path(_ url: URL) -> String? {
        let file = url.standardizedFileURL
        var parent = file
        if (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true {
            parent.deleteLastPathComponent()
        }
        guard let root = root(of: parent) else { return nil }
        return file.path == root
            ? "." : String(file.path.dropFirst(root == "/" ? 1 : root.count + 1))
    }

    private mutating func root(of directory: URL) -> String? {
        let path = directory.path
        if let root = roots[path] { return root }
        guard !path.isEmpty, !misses.contains(path) else { return nil }
        if FileManager.default.fileExists(atPath: directory.appendingPathComponent(".git").path) {
            roots[path] = path
            return path
        }
        if path != "/", let found = root(of: directory.deletingLastPathComponent()) {
            roots[path] = found
            return found
        }
        misses.insert(path)
        return nil
    }
}

struct AppChoice: Codable, Identifiable {
    var id: String
    var enabled = true
}

struct FavoriteFolder: Codable, Identifiable {
    var id: String
    var shortcut: CommandHotkey?
    var url: URL { URL(fileURLWithPath: id, isDirectory: true) }
}

struct FinderOptions: Codable {
    var applications: [AppChoice] = [AppChoice(id: "com.sublimetext.4")]
    var formats: [String] = FileFormat.paths.map(\.rawValue)
    var favoritesEnabled = false
    var favorites: [FavoriteFolder] = []
    var openOnReturn = false
    var rename: CommandHotkey?
    var serviceVisibility: [String: Bool] = [:]

    var activeFavorites: [FavoriteFolder] { favoritesEnabled ? favorites : [] }

    func serviceEnabled(_ id: String) -> Bool {
        serviceVisibility[id]
            ?? (id == FileFormat.sha256.rawValue || FileFormat(rawValue: id) == nil)
    }

    func includes(_ format: FileFormat) -> Bool { formats.contains(format.rawValue) }
}

// Finder can change visibility without writing AppleShowAllFiles.
struct HiddenFilesState: Codable {
    let session: pid_t
    let preference: Bool
    let visible: Bool

    func visibility(session current: pid_t, preference saved: Bool) -> Bool {
        session == current && preference == saved ? visible : saved
    }

    private static let file = Preferences.supportDirectory.appending(path: "FinderVisibility.json")

    private static var savedPreference: Bool {
        let domain = "com.apple.finder" as CFString
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesGetAppBooleanValue("AppleShowAllFiles" as CFString, domain, nil)
    }

    static var showsHidden: Bool {
        let saved = savedPreference
        guard
            let session = NSRunningApplication.runningApplications(
                withBundleIdentifier: "com.apple.finder"
            ).first?.processIdentifier,
            let data = try? Data(contentsOf: file),
            let state = try? JSONDecoder().decode(Self.self, from: data)
        else { return saved }
        return state.visibility(session: session, preference: saved)
    }

    static func willToggle(in finder: NSRunningApplication) {
        let session = finder.processIdentifier
        let state = Self(session: session, preference: savedPreference, visible: !showsHidden)
        do {
            try JSONEncoder().encode(state).write(to: file, options: .atomic)
        } catch {
            ErrorLog.record("Track Finder visibility", error)
        }
    }
}

extension Preferences {
    func includesFormat(_ format: FileFormat) -> Bool {
        format == .sha256 ? shows(.copySHA256) : finderOptions.includes(format)
    }

    var finderOptions: FinderOptions {
        get { finderFeatures ?? FinderOptions() }
        set { finderFeatures = newValue }
    }
}

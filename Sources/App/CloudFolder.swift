import Foundation

struct CloudFolder: Identifiable {
    let url: URL
    let account: String?

    var id: URL { url }

    static func discover(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [Self] {
        let library = home.appending(path: "Library", directoryHint: .isDirectory)
        let iCloud = library.appending(
            path: "Mobile Documents/com~apple~CloudDocs", directoryHint: .isDirectory)
        let storage = library.appending(path: "CloudStorage", directoryHint: .isDirectory)
        var folders = [Self(url: iCloud, account: nil)]
        let prefix = "GoogleDrive-"
        for root in directories(in: storage) where root.lastPathComponent.hasPrefix(prefix) {
            let account = String(root.lastPathComponent.dropFirst(prefix.count))
            // The account root can be read-only. Drive names depend on the account language.
            let drives = directories(in: root)
            for drive in drives.isEmpty ? [root] : drives {
                folders.append(Self(url: drive, account: account))
            }
        }
        return folders
    }

    private static func directories(in parent: URL) -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        let urls = try? FileManager.default.contentsOfDirectory(
            at: parent, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        return (urls ?? []).filter { url in
            guard let values = try? url.resourceValues(forKeys: keys) else { return false }
            return values.isDirectory == true && values.isSymbolicLink != true
        }.sorted { $0.path < $1.path }
    }

    enum Status {
        case checking, granted, readOnly, denied, unavailable
    }

    static func status(for folder: URL, requireWrite: Bool) -> Status {
        guard let directory = opendir(folder.path) else {
            return errno == EACCES || errno == EPERM ? .denied : .unavailable
        }
        defer { closedir(directory) }
        if requireWrite {
            guard access(folder.path, X_OK) == 0 else { return .denied }
            if access(folder.path, W_OK) != 0 { return .readOnly }
        }
        return .granted
    }
}

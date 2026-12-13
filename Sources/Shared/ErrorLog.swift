import Foundation

enum ErrorLog {
    static let limit = 256 * 1024

    static func record(_ action: String, _ error: Error, directory: URL = Preferences.directory) {
        let component = Bundle.main.bundleURL.pathExtension == "appex" ? "Finder" : "MacBeyond"
        // Descriptions and userInfo may contain file paths or clipboard data.
        let reason = "\(type(of: error)) (\((error as NSError).code))"
        let line = "\(Date().ISO8601Format()) | \(component) | \(action) | \(reason)\n"
        let url = directory.appending(path: "errors.log")
        if component != "Finder" {
            try? FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
        }
        let descriptor = open(url.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        guard flock(descriptor, LOCK_EX) == 0 else { return }
        do {
            let size = try file.seekToEnd()
            let entry = Data(line.utf8)
            if size + UInt64(entry.count) > UInt64(limit) {
                try file.seek(toOffset: size - UInt64(limit / 2))
                let tail = try file.read(upToCount: limit / 2) ?? Data()
                try file.seek(toOffset: 0)
                if let newline = tail.firstIndex(of: 10) {
                    try file.write(contentsOf: tail.dropFirst(newline + 1))
                }
                try file.truncate(atOffset: file.offset())
            }
            try file.write(contentsOf: entry)
        } catch {
            // Never recurse into the logger on a write failure.
            return
        }
    }
}

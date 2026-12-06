import CryptoKit
import Foundation

enum FinderFileTransfer {
    static func localDirectory(_ url: URL) throws -> URL {
        let folder = url.resolvingSymlinksInPath().standardizedFileURL
        let path = folder.path
        let cloud = ["/Library/CloudStorage", "/Library/Mobile Documents"]
        guard folder.isFileURL,
            !cloud.contains(where: { path.hasSuffix($0) || path.contains($0 + "/") })
        else { throw CocoaError(.fileWriteUnsupportedScheme) }
        let info = try folder.resourceValues(forKeys: [.isDirectoryKey, .volumeIsLocalKey])
        guard info.isDirectory == true, info.volumeIsLocal == true else {
            throw CocoaError(.fileWriteUnsupportedScheme)
        }
        return folder
    }

    static func transfer(_ source: URL, to folder: URL, move: Bool) throws {
        _ = try localDirectory(source.deletingLastPathComponent())
        let directory = try localDirectory(folder)
        let destination = directory.appending(path: source.lastPathComponent)
        let resolvedSource = source.resolvingSymlinksInPath().standardizedFileURL
        guard source.standardizedFileURL != destination,
            !directory.path.hasPrefix(resolvedSource.path + "/"), directory != resolvedSource
        else { throw CocoaError(.fileWriteFileExists) }

        if move {
            try FileManager.default.moveItem(at: source, to: destination)
        } else {
            try FileManager.default.copyItem(at: source, to: destination)
        }
    }

    static func createLink(to source: URL, in folder: URL, name: String) throws {
        _ = try localDirectory(source.deletingLastPathComponent())
        let directory = try localDirectory(folder)
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            name != ".", name != "..", !name.contains("/"), !name.utf8.contains(0)
        else { throw CocoaError(.fileWriteInvalidFileName) }
        let destination = directory.appending(path: name)
        try FileManager.default.createSymbolicLink(at: destination, withDestinationURL: source)
    }

    static func sha256(_ source: URL) throws -> String {
        _ = try localDirectory(source.deletingLastPathComponent())
        let descriptor = open(source.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw CocoaError(.fileReadUnknown) }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        var hash = SHA256()
        while let data = try file.read(upToCount: 1_048_576), !data.isEmpty {
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

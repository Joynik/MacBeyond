import CryptoKit
import Foundation

enum FinderFileTransfer {
    static func localDirectory(_ url: URL) throws -> URL {
        let folder = url.resolvingSymlinksInPath().standardizedFileURL
        guard folder.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        let info = try folder.resourceValues(forKeys: [.isDirectoryKey, .volumeIsLocalKey])
        guard info.isDirectory == true, info.volumeIsLocal == true else {
            throw CocoaError(.fileWriteUnsupportedScheme)
        }
        return folder
    }

    static func names(_ urls: [URL], full: Bool) throws -> String {
        try urls.map { url in
            if full { return url.lastPathComponent }
            let folder = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory
            return folder == true
                ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        }.joined(separator: "\n")
    }

    static func transfer(_ source: URL, to folder: URL, move: Bool) throws {
        try transfer([source], to: folder, move: move)
    }

    static func transfer(_ sources: [URL], to folder: URL, move: Bool) throws {
        let destinations = try sources.map { try destination(for: $0, in: folder) }
        guard Set(destinations).count == destinations.count else {
            throw CocoaError(.fileWriteFileExists)
        }
        for (source, destination) in zip(sources, destinations) {
            if move {
                try FileManager.default.moveItem(at: source, to: destination)
            } else {
                try FileManager.default.copyItem(at: source, to: destination)
            }
        }
    }

    private static func destination(for source: URL, in folder: URL) throws -> URL {
        _ = try localDirectory(source.deletingLastPathComponent())
        let directory = try localDirectory(folder)
        let destination = directory.appending(path: source.lastPathComponent)
        let resolvedSource = source.resolvingSymlinksInPath().standardizedFileURL
        guard source.standardizedFileURL != destination,
            !directory.path.hasPrefix(resolvedSource.path + "/"), directory != resolvedSource
        else { throw CocoaError(.fileWriteFileExists) }

        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw CocoaError(.fileWriteFileExists)
        }
        return destination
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
        let file = try regularFile(source)
        defer { try? file.close() }
        return try stream(file, SHA256())
    }

    static func regularFile(_ source: URL) throws -> FileHandle {
        _ = try localDirectory(source.deletingLastPathComponent())
        let descriptor = open(source.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw CocoaError(.fileReadUnknown) }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            try? file.close()
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        return file
    }
}

enum FinderService: String, CaseIterable, Sendable {
    case terminal, copyPath, copyName, copyFullName, cut, moveTo, copyTo, copySHA256
    case symbolicLink, paste, pasteSymbolicLink, invertSelection

    func destination(_ urls: [URL]) throws -> URL {
        guard urls.count == 1 else { throw CocoaError(.fileWriteUnsupportedScheme) }
        return try FinderFileTransfer.localDirectory(urls[0])
    }
}

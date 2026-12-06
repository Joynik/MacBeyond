import AppKit

@MainActor
enum TerminalLauncher {
    static func open(_ target: URL, in terminal: FinderTerminal) async throws {
        guard target.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let item = target.resolvingSymlinksInPath()
        guard
            !["/Library/CloudStorage", "/Library/Mobile Documents"].contains(where: {
                item.path.hasSuffix($0) || item.path.contains($0 + "/")
            })
        else { throw CocoaError(.fileReadUnsupportedScheme) }
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .volumeIsLocalKey]
        let info = try item.resourceValues(forKeys: keys)
        guard info.volumeIsLocal == true, info.isDirectory == true || info.isRegularFile == true
        else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let file = info.isDirectory == true ? nil : item
        let folder = file == nil ? item : item.deletingLastPathComponent()
        let workspace = NSWorkspace.shared
        guard let app = workspace.urlForApplication(withBundleIdentifier: terminal.bundleID) else {
            let language = Preferences.load().language ?? .system
            throw CocoaError(
                .fileNoSuchFile,
                userInfo: [
                    NSLocalizedDescriptionKey: String(
                        format: language.text("terminal.not.installed"), terminal.name)
                ])
        }

        let config = NSWorkspace.OpenConfiguration()
        switch terminal {
        case .warp:
            let url = try warpURL(for: folder, file: file)
            _ = try await workspace.open([url], withApplicationAt: app, configuration: config)
        case .macOS:
            try await openNativeTerminal(at: app, folder: folder, file: file, config: config)
        case .rex:
            _ = try await workspace.openApplication(at: app, configuration: config)
            let cli = app.appending(path: "Contents/Helpers/Rex Server.rex/Contents/MacOS/rex")
            var arguments = ["new", "--cwd", folder.path]
            if let file {
                arguments += ["--shell=none", "--keep-open", "--"] + readCommand(for: file)
            }
            try await run(cli, arguments)
        case .cmux:
            _ = try await workspace.openApplication(at: app, configuration: config)
            let cli = app.appending(path: "Contents/Resources/bin/cmux")
            var arguments = ["new-workspace", "--cwd", folder.path, "--focus", "true"]
            if let file { arguments += ["--command", shellCommand(for: file)] }
            try await run(cli, arguments)
        }
    }

    private static func openNativeTerminal(
        at app: URL, folder: URL, file: URL?, config: NSWorkspace.OpenConfiguration
    ) async throws {
        let script = try file.map { try terminalScript(for: $0) }
        do {
            _ = try await NSWorkspace.shared.open(
                [script ?? folder], withApplicationAt: app, configuration: config)
        } catch {
            if let script {
                try? FileManager.default.removeItem(at: script.deletingLastPathComponent())
            }
            throw error
        }
    }

    private static func readCommand(for file: URL) -> [String] {
        ["/usr/bin/env", "LESSSECURE=1", "/usr/bin/less", "--", file.path]
    }

    private static func shellCommand(for file: URL) -> String {
        readCommand(for: file).map(shellQuote).joined(separator: " ")
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func terminalScript(for file: URL) throws -> URL {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appending(path: "MacBeyond-" + UUID().uuidString)
        try manager.createDirectory(
            at: directory, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        let script = directory.appending(path: "Open in Terminal.command")
        let cleanup =
            "/bin/rm -f -- \(shellQuote(script.path)); /bin/rmdir -- \(shellQuote(directory.path))"
        let content = """
            #!/bin/sh
            \(cleanup)
            cd \(shellQuote(file.deletingLastPathComponent().path)) || exit 1
            exec \(shellCommand(for: file))
            """
        do {
            try Data(content.utf8).write(to: script, options: .atomic)
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        } catch {
            try? manager.removeItem(at: directory)
            throw error
        }
        return script
    }

    private static func warpURL(for folder: URL, file: URL?) throws -> URL {
        var url = URLComponents()
        url.scheme = "warp"
        if let file {
            url.host = "launch"
            let directory = FileManager.default.homeDirectoryForCurrentUser
                .appending(path: ".warp/launch_configurations", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            let name = "MacBeyond-" + UUID().uuidString
            let location = directory.appending(path: name + ".yaml")
            let commands = [["exec": shellCommand(for: file)]]
            let layout: [String: Any] = ["cwd": folder.path, "commands": commands]
            let windows = [["tabs": [["layout": layout]]]]
            let config: [String: Any] = ["name": name, "windows": windows]
            // JSON syntax is valid YAML and preserves filenames containing punctuation.
            try JSONSerialization.data(withJSONObject: config).write(to: location, options: .atomic)
            url.path = "/" + name
            Task {
                try? await Task.sleep(for: .seconds(60))
                try? FileManager.default.removeItem(at: location)
            }
        } else {
            url.host = "action"
            url.path = "/new_tab"
            url.queryItems = [URLQueryItem(name: "path", value: folder.path)]
        }
        guard let target = url.url else { throw CocoaError(.fileReadInvalidFileName) }
        return target
    }

    private static func run(_ executable: URL, _ arguments: [String]) async throws {
        try await Task.detached {
            let process = Process()
            let output = Pipe()
            process.executableURL = executable
            process.arguments = arguments
            process.standardOutput = output
            process.standardError = output
            try process.run()
            let response = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw CocoaError(
                    .executableLoad,
                    userInfo: [
                        NSLocalizedDescriptionKey: String(bytes: response, encoding: .utf8)
                            ?? executable.lastPathComponent
                    ]
                )
            }
        }.value
    }
}

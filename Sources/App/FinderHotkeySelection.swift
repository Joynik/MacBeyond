import AppKit

enum FinderHotkeySelection {
    private static let folderScript = """
        if (count of Finder windows) is greater than 0 then
            set currentFolder to target of front Finder window
        else
            set currentFolder to desktop
        end if
        """

    static func folder() throws -> URL {
        let result = try execute(folderScript + "\nreturn POSIX path of (currentFolder as alias)")
        guard let path = result.stringValue, path.hasPrefix("/") else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static func urls(allowsFolder: Bool) throws -> [URL] {
        let result = try execute(
            """
            set selectedPaths to {}
            repeat with selectedItem in (get selection)
                set end of selectedPaths to POSIX path of (selectedItem as alias)
            end repeat
            return selectedPaths
            """)
        guard result.numberOfItems > 0 else { return allowsFolder ? [try folder()] : [] }
        return try (1...result.numberOfItems).map { index in
            guard let path = result.atIndex(index)?.stringValue, path.hasPrefix("/") else {
                throw CocoaError(.fileReadNoSuchFile)
            }
            return URL(fileURLWithPath: path)
        }
    }

    static func invert(in directory: URL) throws {
        guard try folder().standardizedFileURL.path == directory.standardizedFileURL.path else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        _ = try run(inversionScript)
    }

    static let inversionScript = """
        use framework "Foundation"
        tell application id "com.apple.finder"
        \(folderScript)
        set oldNames to {}
        repeat with oldItem in (get selection)
            set end of oldNames to (get name of oldItem)
        end repeat
        set excluded to current application's NSSet's setWithArray:oldNames
        set nextSelection to {}
        set candidateNames to name of every item of currentFolder
        repeat with candidateName in candidateNames
            set entryName to contents of candidateName
            if not (excluded's containsObject:entryName) then
                set end of nextSelection to a reference to item entryName of currentFolder
            end if
        end repeat
        set selection to nextSelection
        end tell
        """

    private static func execute(_ body: String) throws -> NSAppleEventDescriptor {
        try run("tell application id \"com.apple.finder\"\n" + body + "\nend tell")
    }

    private static func run(_ source: String) throws -> NSAppleEventDescriptor {
        let script = NSAppleScript(source: source)
        var error: NSDictionary?
        guard let result = script?.executeAndReturnError(&error), error == nil else {
            throw NSError(
                domain: "FinderHotkeySelection",
                code: error?[NSAppleScript.errorNumber] as? Int ?? 0,
                userInfo: [
                    NSLocalizedDescriptionKey: error?[NSAppleScript.errorMessage] ?? "Finder"
                ])
        }
        return result
    }
}

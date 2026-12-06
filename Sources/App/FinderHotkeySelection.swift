import AppKit

enum FinderHotkeySelection {
    static func url(allowsFolder: Bool) throws -> URL? {
        let useFolder = allowsFolder ? "true" : "false"
        let script = NSAppleScript(
            source: """
                tell application id "com.apple.finder"
                    set selectedItems to selection
                    if (count of selectedItems) is 1 then
                        return POSIX path of ((item 1 of selectedItems) as alias)
                    end if
                    if (count of selectedItems) is 0 and \(useFolder) then
                        if (count of Finder windows) is greater than 0 then
                            return POSIX path of (target of front Finder window as alias)
                        end if
                        return POSIX path of (desktop as alias)
                    end if
                    return ""
                end tell
                """)
        var error: NSDictionary?
        let result = script?.executeAndReturnError(&error)
        if let error {
            throw NSError(
                domain: "FinderHotkeySelection",
                code: error[NSAppleScript.errorNumber] as? Int ?? 0,
                userInfo: [NSLocalizedDescriptionKey: error[NSAppleScript.errorMessage] ?? "Finder"]
            )
        }
        guard let path = result?.stringValue, path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path)
    }
}

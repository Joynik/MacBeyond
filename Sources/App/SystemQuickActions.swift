import AppKit
import ObjectiveC

@MainActor
enum SystemQuickActions {
    private static let cornerKeys = ["tl", "tr", "bl", "br"].map { "wvous-\($0)-corner" }
    private static let cornerBackup = "quickActions.hotCorners"
    private static let fnKey = "com.apple.keyboard.fnState"
    private static let dock = "com.apple.dock" as CFString
    private static let brightness = dlopen(
        "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)

    private static let graphics = dlopen(
        "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY)
    private static let grayscaleGetter = graphics.flatMap { dlsym($0, "CGDisplayUsesForceToGray") }
    private static let grayscaleSetter = graphics.flatMap { dlsym($0, "CGDisplayForceToGray") }

    static func state(_ action: QuickAction) -> Bool? {
        switch action {
        case .darkMode: return systemPreference("AppleInterfaceStyle") as? String == "Dark"
        case .trueTone: return trueToneClient().flatMap { boolProperty("enabled", on: $0) }
        case .grayscale: return grayscaleState()
        case .nightShift: return nightShiftClient().flatMap { nightShiftState(on: $0) }
        case .lowPower: return ProcessInfo.processInfo.isLowPowerModeEnabled
        case .corners:
            CFPreferencesAppSynchronize(dock)
            return cornerKeys.contains { key in
                let value = cornerValue(key) ?? (key == "wvous-br-corner" ? 14 : 0)
                return value > 1
            }
        case .functionKeys: return (systemPreference(fnKey) as? NSNumber)?.boolValue ?? false
        case .muteSound, .muteMicrophone:
            return AudioQuickActions.state(input: action == .muteMicrophone)
        default: return nil
        }
    }

    static func run(_ action: QuickAction, language: AppLanguage) async throws {
        switch action {
        case .darkMode:
            try script(
                """
                tell application "System Events" to tell appearance preferences to set dark mode to not dark mode
                """)
        case .trueTone: try toggleTrueTone()
        case .grayscale: try toggleGrayscale()
        case .nightShift:
            guard let client = nightShiftClient(), let current = nightShiftState(on: client)
            else { throw QuickActionError.unavailable }
            try setDisplayClientEnabled(!current, on: client)
        case .lowPower:
            let newValue = ProcessInfo.processInfo.isLowPowerModeEnabled ? 0 : 1
            try script(
                "do shell script \"/usr/bin/pmset -a lowpowermode \(newValue)\" with administrator privileges"
            )
        case .corners: try await toggleCorners()
        case .functionKeys: try await toggleFunctionKeys()
        case .muteSound, .muteMicrophone:
            try await AudioQuickActions.toggle(input: action == .muteMicrophone)
        default: try await runOneShot(action, language: language)
        }
    }

    private static func restart(_ action: QuickAction, language: AppLanguage) throws {
        let finder = action == .restartFinder
        let detail =
            finder ? "Restart Finder? Active file operations may stop." : "Restart the Dock?"
        guard confirm(action, detail: detail, language: language) else { return }
        let id = finder ? "com.apple.finder" : "com.apple.dock"
        guard
            let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first,
            app.processIdentifier > 0, kill(app.processIdentifier, SIGTERM) == 0
        else { throw QuickActionError.failed }
    }

    private static func runOneShot(_ action: QuickAction, language: AppLanguage) async throws {
        switch action {
        case .restartFinder, .restartDock:
            try restart(action, language: language)
        case .activityMonitor:
            let workspace = NSWorkspace.shared
            guard
                let url = workspace.urlForApplication(
                    withBundleIdentifier: "com.apple.ActivityMonitor")
            else { throw QuickActionError.unavailable }
            _ = try await workspace.openApplication(at: url, configuration: .init())
        case .sleepDisplay: try await SystemCommand.run("/usr/bin/pmset", ["displaysleepnow"])
        case .emptyTrash:
            let question = "Permanently delete all items in the Trash?"
            if confirm(.emptyTrash, detail: question, language: language) {
                try script("tell application id \"com.apple.finder\" to empty trash")
            }
        case .eject:
            try await ejectExternalDisks(language: language)
        case .clearAll, .clearVisible:
            try await NotificationQuickActions.clear(all: action == .clearAll)
        default: break
        }
    }

    private static func script(_ source: String) throws {
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error, error[NSAppleScript.errorNumber] as? Int != -128 {
            throw QuickActionError.failed
        }
    }

    static func systemPreference(_ key: String) -> Any? {
        CFPreferencesSynchronize(
            kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        return CFPreferencesCopyValue(
            key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost)
    }

    private static func toggleFunctionKeys() async throws {
        let enabled = state(.functionKeys) != true
        CFPreferencesSetValue(
            fnKey as CFString, enabled ? kCFBooleanTrue : kCFBooleanFalse,
            kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard
            CFPreferencesSynchronize(
                kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
            )
        else { throw QuickActionError.failed }
        try await SystemCommand.run(
            "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings",
            ["-u"])
    }

    private static func cornerValue(_ key: String) -> Int? {
        CFPreferencesCopyAppValue(key as CFString, dock) as? Int
    }

    private static func toggleCorners() async throws {
        CFPreferencesAppSynchronize(dock)
        if state(.corners) == true {
            let backup = Dictionary(
                uniqueKeysWithValues: cornerKeys.map { ($0, cornerValue($0) ?? -1) })
            UserDefaults.standard.set(backup, forKey: cornerBackup)
            for key in cornerKeys { CFPreferencesSetAppValue(key as CFString, 1 as CFNumber, dock) }
        } else {
            guard
                let backup = UserDefaults.standard.dictionary(forKey: cornerBackup)
                    as? [String: Int]
            else { throw QuickActionError.unavailable }
            for key in cornerKeys {
                guard let value = backup[key] else { continue }
                CFPreferencesSetAppValue(key as CFString, value < 0 ? nil : value as CFNumber, dock)
            }
        }
        guard CFPreferencesAppSynchronize(dock) else { throw QuickActionError.failed }
        try await SystemCommand.run("/usr/bin/killall", ["Dock"])
        if state(.corners) == true { UserDefaults.standard.removeObject(forKey: cornerBackup) }
    }

    private static func grayscaleState() -> Bool? {
        guard let grayscaleGetter, grayscaleSetter != nil else { return nil }
        return unsafeBitCast(grayscaleGetter, to: (@convention(c) () -> Bool).self)()
    }

    private static func toggleGrayscale() throws {
        guard let current = grayscaleState(), let grayscaleSetter
        else { throw QuickActionError.unavailable }
        unsafeBitCast(grayscaleSetter, to: (@convention(c) (Bool) -> Void).self)(!current)
        guard grayscaleState() == !current else { throw QuickActionError.failed }
    }

    private static func nightShiftClient() -> NSObject? {
        guard brightness != nil, let type = NSClassFromString("CBBlueLightClient") as? NSObject.Type
        else { return nil }
        return type.init()
    }

    private static func nightShiftState(on client: NSObject) -> Bool? {
        let selector = NSSelectorFromString("getBlueLightStatus:")
        guard client.responds(to: selector), let method = client.method(for: selector)
        else { return nil }
        let get = unsafeBitCast(
            method, to: (@convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> Bool).self
        )
        // CoreBrightness StatusData on arm64 stores enabled at byte 1 and available at byte 32.
        return withUnsafeTemporaryAllocation(byteCount: 40, alignment: 8) { status in
            status.initializeMemory(as: UInt8.self, repeating: 0)
            guard let buffer = status.baseAddress, get(client, selector, buffer), status[32] != 0
            else { return nil }
            return status[1] != 0
        }
    }

    private static func trueToneClient() -> NSObject? {
        guard brightness != nil, let type = NSClassFromString("CBTrueToneClient") as? NSObject.Type
        else { return nil }
        let client = type.init()
        guard boolProperty("supported", on: client) == true,
            boolProperty("available", on: client) == true
        else { return nil }
        return client
    }

    private static func boolProperty(_ name: String, on client: NSObject) -> Bool? {
        let selector = NSSelectorFromString(name)
        guard client.responds(to: selector), let method = client.method(for: selector) else {
            return nil
        }
        return unsafeBitCast(method, to: (@convention(c) (AnyObject, Selector) -> Bool).self)(
            client, selector)
    }

    private static func toggleTrueTone() throws {
        guard let client = trueToneClient(), let current = boolProperty("enabled", on: client)
        else { throw QuickActionError.unavailable }
        try setDisplayClientEnabled(!current, on: client)
    }

    private static func setDisplayClientEnabled(_ enabled: Bool, on client: NSObject) throws {
        let selector = NSSelectorFromString("setEnabled:")
        guard client.responds(to: selector), let method = client.method(for: selector)
        else { throw QuickActionError.unavailable }
        let set = unsafeBitCast(
            method, to: (@convention(c) (AnyObject, Selector, Bool) -> Bool).self)
        guard set(client, selector, enabled) else { throw QuickActionError.failed }
    }

    private static func confirm(
        _ action: QuickAction, detail: String, language: AppLanguage
    ) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = language.text(action.rawValue)
        alert.informativeText = language.text(detail)
        let cancel = alert.addButton(withTitle: language.text("Cancel"))
        cancel.keyEquivalent = "\r"
        alert.addButton(withTitle: language.text("Continue")).keyEquivalent = ""
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }

    private static func ejectExternalDisks(language: AppLanguage) async throws {
        let data = try await SystemCommand.run(
            "/usr/sbin/diskutil", ["list", "-plist", "external", "physical"], capture: true)
        let plist =
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        guard let disks = plist?["WholeDisks"] as? [String], !disks.isEmpty else { return }
        guard
            confirm(
                .eject, detail: "Eject all connected external physical disks?", language: language)
        else { return }
        let currentData = try await SystemCommand.run(
            "/usr/sbin/diskutil", ["list", "-plist", "external", "physical"], capture: true)
        let current =
            try PropertyListSerialization.propertyList(from: currentData, format: nil)
            as? [String: Any]
        let targets = Set(disks).intersection(current?["WholeDisks"] as? [String] ?? [])
        var failed = false
        for disk in targets {
            do { try await SystemCommand.run("/usr/sbin/diskutil", ["eject", disk]) } catch {
                failed = true
            }
        }
        if failed { throw QuickActionError.failed }
    }
}

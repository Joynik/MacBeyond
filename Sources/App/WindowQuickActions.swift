import AppKit
import ApplicationServices

@MainActor
enum WindowQuickActions {
    static func run(_ action: QuickAction, active: NSRunningApplication?) throws {
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular
                && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }
        switch action {
        case .quitAll, .quitOthers:
            let targets = selectedApps(apps, action: action, active: active)
            for app in targets where app.bundleIdentifier != "com.apple.finder" {
                app.terminate()
            }
        case .hideAll:
            for app in apps { app.hide() }
        case .minimizeAll, .minimizeOthers, .restore, .minimizeActive:
            guard AppControl.allowed() else { throw QuickActionError.accessibility }
            let targets = selectedApps(apps, action: action, active: active)
            let results = targets.map { minimizeWindows(of: $0, minimized: action != .restore) }
            if results.contains(false) { throw QuickActionError.failed }
        default: break
        }
    }

    private static func selectedApps(
        _ apps: [NSRunningApplication], action: QuickAction, active: NSRunningApplication?
    ) -> [NSRunningApplication] {
        switch action {
        case .minimizeActive: return apps.filter { $0 == active }
        case .minimizeOthers, .quitOthers:
            guard let active, !active.isTerminated, apps.contains(active) else { return [] }
            return apps.filter { $0 != active }
        default: return apps
        }
    }

    private static func minimizeWindows(of app: NSRunningApplication, minimized: Bool) -> Bool {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.15)
        var value: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value)
                == .success,
            let windows = value as? [AXUIElement]
        else { return false }
        var success = true
        for window in windows {
            var writable = DarwinBoolean(false)
            let attribute = kAXMinimizedAttribute as CFString
            let status = AXUIElementIsAttributeSettable(window, attribute, &writable)
            if status == .attributeUnsupported || status == .invalidUIElement { continue }
            guard status == .success else {
                success = false
                continue
            }
            guard writable.boolValue else { continue }
            let result = AXUIElementSetAttributeValue(
                window, kAXMinimizedAttribute as CFString,
                minimized ? kCFBooleanTrue : kCFBooleanFalse)
            if result != .success && result != .invalidUIElement { success = false }
        }
        return success
    }
}

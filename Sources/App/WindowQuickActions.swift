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
            guard AXIsProcessTrusted() else { throw QuickActionError.accessibility }
            let targets = selectedApps(apps, action: action, active: active)
            for app in targets { minimizeWindows(of: app, minimized: action != .restore) }
        default: break
        }
    }

    private static func selectedApps(
        _ apps: [NSRunningApplication], action: QuickAction, active: NSRunningApplication?
    ) -> [NSRunningApplication] {
        switch action {
        case .minimizeActive: return apps.filter { $0 == active }
        case .minimizeOthers, .quitOthers:
            guard let active else { return [] }
            return apps.filter { $0 != active }
        default: return apps
        }
    }

    private static func minimizeWindows(of app: NSRunningApplication, minimized: Bool) {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.15)
        var value: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value)
                == .success,
            let windows = value as? [AXUIElement]
        else { return }
        for window in windows {
            AXUIElementSetAttributeValue(
                window, kAXMinimizedAttribute as CFString,
                minimized ? kCFBooleanTrue : kCFBooleanFalse)
        }
    }
}

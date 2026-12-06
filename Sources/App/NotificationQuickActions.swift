import AppKit
import ApplicationServices

@MainActor
enum NotificationQuickActions {
    static func clear(all: Bool) async throws {
        guard AXIsProcessTrusted() else { throw QuickActionError.accessibility }
        guard let center = application("com.apple.notificationcenterui") else {
            throw QuickActionError.unavailable
        }
        var panel = notificationPanel(center)
        var opened = false
        if all, panel == nil {
            guard pressClock() else { throw QuickActionError.unavailable }
            opened = true
            try await Task.sleep(for: .milliseconds(400))
            panel = notificationPanel(center)
        }
        defer {
            if opened, notificationPanel(center) != nil { _ = pressClock() }
        }

        let roots = all ? panel.map { [$0] } ?? [] : elements(center, kAXWindowsAttribute)
        if all && roots.isEmpty { throw QuickActionError.unavailable }
        for root in roots {
            let nodes = descendants(
                root, attribute: all ? kAXChildrenAttribute : kAXVisibleChildrenAttribute)
            for item in nodes { try dismiss(item, all: all) }
        }
    }

    private static func dismiss(_ item: AXUIElement, all: Bool) throws {
        let role = value(item, kAXSubroleAttribute) as? String
        let stack = role == "AXNotificationCenterAlertStack"
        guard role == "AXNotificationCenterAlert" || (all && stack) else { return }
        var names: CFArray?
        guard AXUIElementCopyActionNames(item, &names) == .success else { return }
        let verbs =
            stack
            ? ["Clear All", "Очистить все", "Очистить всё", "Очистити все"]
            : ["AXClose", "Close", "Закрыть", "Закрити", "Вилучити"]
        guard
            let action = (names as? [String])?.first(where: { names in
                verbs.contains { names.localizedCaseInsensitiveContains($0) }
            })
        else { throw QuickActionError.unavailable }
        let result = AXUIElementPerformAction(item, action as CFString)
        if result != .success && result != .invalidUIElement { throw QuickActionError.failed }
    }

    private static func notificationPanel(_ app: AXUIElement) -> AXUIElement? {
        elements(app, kAXWindowsAttribute).first {
            let identifier = value($0, kAXIdentifierAttribute) as? String ?? ""
            let title = value($0, kAXTitleAttribute) as? String ?? ""
            return identifier.localizedCaseInsensitiveContains("NotificationCenter")
                || ["Notification Center", "Центр уведомлений", "Центр сповіщень"].contains(title)
                || descendants($0, attribute: kAXChildrenAttribute).contains {
                    value($0, kAXRoleAttribute) as? String == kAXScrollAreaRole
                }
        }
    }

    private static func pressClock() -> Bool {
        for bundle in ["com.apple.controlcenter", "com.apple.notificationcenterui"] {
            guard let app = application(bundle) else { continue }
            let bars = elements(app, "AXExtrasMenuBar") + elements(app, kAXMenuBarAttribute)
            for element in bars.flatMap({ descendants($0, attribute: kAXChildrenAttribute) }) {
                let identifier = value(element, kAXIdentifierAttribute) as? String ?? ""
                guard identifier.localizedCaseInsensitiveContains("clock") else { continue }
                if AXUIElementPerformAction(element, kAXPressAction as CFString) == .success {
                    return true
                }
            }
        }
        return false
    }

    private static func application(_ bundle: String) -> AXUIElement? {
        guard
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
                .first
        else { return nil }
        let app = AXUIElementCreateApplication(running.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.2)
        return app
    }

    private static func descendants(
        _ root: AXUIElement, attribute: String, depth: Int = 0
    ) -> [AXUIElement] {
        guard depth < 12 else { return [] }
        let children =
            (value(root, attribute) as? [AXUIElement]) ?? elements(root, kAXChildrenAttribute)
        return [root] + children.flatMap { descendants($0, attribute: attribute, depth: depth + 1) }
    }

    private static func elements(_ item: AXUIElement, _ attribute: String) -> [AXUIElement] {
        if let array = value(item, attribute) as? [AXUIElement] { return array }
        guard let result = value(item, attribute), CFGetTypeID(result) == AXUIElementGetTypeID()
        else { return [] }
        return [
            Unmanaged<AXUIElement>.fromOpaque(Unmanaged.passUnretained(result).toOpaque())
                .takeUnretainedValue()
        ]
    }

    private static func value(_ item: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, attribute as CFString, &result) == .success else {
            return nil
        }
        return result
    }
}

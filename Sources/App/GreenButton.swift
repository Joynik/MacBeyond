import AppKit
import ApplicationServices

@MainActor
final class GreenButton {
    private var originals: [(window: AXUIElement, frame: CGRect)] = []

    func handle(_ point: CGPoint) -> Bool {
        var hit: AXUIElement?
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.04)
        guard
            AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit)
                == .success,
            let hit
        else { return false }
        AXUIElementSetMessagingTimeout(hit, 0.04)
        guard let role = attribute(hit, kAXSubroleAttribute) as? String,
            ["AXFullScreenButton", "AXZoomButton"].contains(role),
            attribute(hit, kAXEnabledAttribute) as? Bool == true,
            let parent = attribute(hit, kAXWindowAttribute),
            CFGetTypeID(parent) == AXUIElementGetTypeID()
        else { return false }
        let window = unsafeDowncast(parent, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(window, 0.04)
        guard attribute(window, "AXFullScreen") as? Bool != true,
            writable(window, kAXPositionAttribute), writable(window, kAXSizeAttribute),
            let frame = frame(of: window), let target = visibleFrame(at: point)
        else { return false }
        DispatchQueue.main.async {
            self.toggle(window, frame: frame, target: target)
        }
        return true
    }

    private func toggle(_ window: AXUIElement, frame: CGRect, target: CGRect) {
        let index = originals.firstIndex { CFEqual($0.window, window) }
        let destination = index.map { originals[$0].frame } ?? target
        var position = destination.origin
        var size = destination.size
        guard let point = AXValueCreate(.cgPoint, &position),
            let dimensions = AXValueCreate(.cgSize, &size)
        else { return }
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        // Shrink first when restoring near a screen edge.
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, dimensions)
        let moved = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, point)
        let resized = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, dimensions)
        if let index {
            if moved == .success && resized == .success { originals.remove(at: index) }
        } else {
            if originals.count >= 128 { originals.removeFirst() }
            originals.append((window, frame))
        }
        if moved != .success || resized != .success {
            let status = moved != .success ? moved : resized
            ErrorLog.record(
                "Resize window", NSError(domain: "Accessibility", code: Int(status.rawValue)))
        }
    }

    private func visibleFrame(at point: CGPoint) -> CGRect? {
        guard let top = NSScreen.screens.first?.frame.maxY else { return nil }
        let click = CGPoint(x: point.x, y: top - point.y)
        guard let area = NSScreen.screens.first(where: { $0.frame.contains(click) })?.visibleFrame
        else { return nil }
        return CGRect(x: area.minX, y: top - area.maxY, width: area.width, height: area.height)
    }

    private func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    private func writable(_ window: AXUIElement, _ key: String) -> Bool {
        var flag = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(window, key as CFString, &flag) == .success
            && flag.boolValue
    }

    private func frame(of window: AXUIElement) -> CGRect? {
        var point = CGPoint.zero
        var size = CGSize.zero
        guard let position = attribute(window, kAXPositionAttribute),
            let dimensions = attribute(window, kAXSizeAttribute),
            CFGetTypeID(position) == AXValueGetTypeID(),
            CFGetTypeID(dimensions) == AXValueGetTypeID(),
            AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &point),
            AXValueGetValue(unsafeDowncast(dimensions, to: AXValue.self), .cgSize, &size)
        else { return nil }
        return CGRect(origin: point, size: size)
    }
}

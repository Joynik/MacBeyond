import AppKit
import ApplicationServices
import Carbon.HIToolbox

@MainActor
final class FinderCutPasteShortcut {
    var commandHandler: ((CGEvent) -> Bool)?
    private var tap: CFMachPort?

    func start() {
        guard tap == nil, AXIsProcessTrusted() else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask,
                callback: { _, type, event, context in
                    if let context {
                        let shortcut = Unmanaged<FinderCutPasteShortcut>.fromOpaque(context)
                            .takeUnretainedValue()
                        if MainActor.assumeIsolated({ shortcut.handle(type, event: event) }) {
                            return nil
                        }
                    }
                    return Unmanaged.passUnretained(event)
                }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        else { return }
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    private func handle(_ type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        if type == .keyDown, commandHandler?(event) == true { return true }
        let primary: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate]
        let modifiers = event.flags.intersection(primary.union([.maskShift, .maskSecondaryFn]))
        guard type == .keyDown, modifiers == .maskCommand,
            event.getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_V,
            let app = NSWorkspace.shared.frontmostApplication,
            app.bundleIdentifier == "com.apple.finder",
            let transfer = FinderClipboardItem.read(), transfer.kind == .cut,
            Preferences.load().shows(.cut),
            transfer.sourceMatches, finderFileViewIsFocused(pid: app.processIdentifier)
        else { return false }

        // Finder performs Move Item Here using its native collision and volume handling.
        event.flags.insert(.maskAlternate)
        return false
    }

    func finderFileViewIsFocused(pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.06)
        var value: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &value)
                == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return false }
        let element = Unmanaged<AXUIElement>.fromOpaque(Unmanaged.passUnretained(value).toOpaque())
            .takeUnretainedValue()
        var role: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
            let role = role as? String
        else { return false }
        let fileRoles =
            ["AXOutline", "AXList", "AXTable", "AXScrollArea"]
            + ["AXBrowser", "AXCollection", "AXGrid"]
        return fileRoles.contains(role)
    }
}

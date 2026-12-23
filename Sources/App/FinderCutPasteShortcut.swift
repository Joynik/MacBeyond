import AppKit
import ApplicationServices
import Carbon.HIToolbox

@MainActor
final class FinderCutPasteShortcut {
    var pasteHandler: ((Int) -> Void)?
    var commandHandler: ((CGEvent) -> Bool)?
    private var tap: CFMachPort?

    private let typing = TypingActions()
    private let greenButton = GreenButton()
    private var consumeRelease = false
    private var quit = QuitProtection()
    private var cutEnabled = false
    private var pasteAsFile = false
    private var maximize = false
    private var protect = false

    init() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(saved), name: Preferences.didSave, object: nil)
    }

    @objc private func saved(_ note: Notification) {
        if let preferences = note.object as? Preferences { configure(preferences) }
    }

    private func configure(_ preferences: Preferences) {
        cutEnabled = preferences.shows(.cut)
        pasteAsFile = preferences.pasteAsFile == true
        typing.configure(preferences)
        maximize = preferences.maximizeGreenButton == true
        protect = preferences.protectQuit == true
        quit = QuitProtection()
    }

    func start() {
        configure(PreferencesStore.shared.current)
        guard tap == nil, AXIsProcessTrusted() else { return }
        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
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

    func handle(_ type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        if type == .leftMouseUp {
            defer { consumeRelease = false }
            return consumeRelease
        }
        let primary: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate]
        let modifiers = event.flags.intersection(primary.union([.maskShift, .maskSecondaryFn]))
        if type == .leftMouseDown {
            quit = QuitProtection()
            consumeRelease = maximize && modifiers.isEmpty && greenButton.handle(event.location)
            return consumeRelease
        }
        guard type == .keyDown else { return false }
        if ShortcutRecorder.isRecording {
            quit = QuitProtection()
            return false
        }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        if protect, modifiers == .maskCommand, code == kVK_ANSI_Q {
            guard let app = NSWorkspace.shared.frontmostApplication else { return false }
            return !quit.allowsQuit(
                pid: app.processIdentifier, time: event.timestamp,
                repeated: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
        }
        quit = QuitProtection()
        return handleShortcut(event, modifiers: modifiers)
    }

    private func handleShortcut(_ event: CGEvent, modifiers: CGEventFlags) -> Bool {
        if event.getIntegerValueField(.eventSourceUserData) == TypingActions.renameMarker {
            return false
        }
        if commandHandler?(event) == true { return true }
        if typing.handle(event, inFileView: finderFileViewIsFocused) { return true }
        if modifiers == [.maskCommand, .maskShift] {
            guard
                event.getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_Period,
                event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
                let finder = NSWorkspace.shared.frontmostApplication,
                finder.bundleIdentifier == "com.apple.finder"
            else { return false }
            DispatchQueue.main.async { HiddenFilesState.willToggle(in: finder) }
            return false
        }
        guard modifiers == .maskCommand,
            event.getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_V,
            let app = NSWorkspace.shared.frontmostApplication,
            app.bundleIdentifier == "com.apple.finder",
            finderFileViewIsFocused(pid: app.processIdentifier)
        else { return false }

        return handlePaste(event)
    }

    private func handlePaste(_ event: CGEvent) -> Bool {
        guard cutEnabled || pasteAsFile else { return false }
        let board = NSPasteboard.general
        let revision = board.changeCount
        let items = FinderClipboardItem.readAll(from: board, ifUnchanged: revision)
        if items.first?.kind == .cut {
            guard cutEnabled, items.allSatisfy(\.sourceMatches), board.changeCount == revision
            else {
                return false
            }
            // Finder handles native collisions and cross-volume moves.
            event.flags.insert(.maskAlternate)
            return false
        }
        guard pasteAsFile, FinderPaste.accepts(board), board.changeCount == revision,
            let pasteHandler
        else { return false }
        if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            pasteHandler(revision)
        }
        return true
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

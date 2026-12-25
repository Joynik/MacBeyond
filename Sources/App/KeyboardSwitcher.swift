import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics

@MainActor
@Observable
final class KeyboardSwitcher {
    private static let optionKeys: Set<Int> = [58, 61]
    static let shortcutModifiers = ShortcutRecorder.modifiers
    private static let eventMask: CGEventMask =
        (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        | (1 << CGEventType.flagsChanged.rawValue)

    private(set) var indicatorUpdateFailed = false
    private(set) var systemIndicatorHidden = false
    private(set) var preferences = KeyboardPreferences()
    private(set) var guidePreferences = ShortcutGuidePreferences()
    private(set) var guideHasAccessibility = false
    let extraLayouts = ExtraLayouts()
    private let guide = ShortcutGuide()
    private(set) var sources: [KeyboardSource] = []
    private(set) var listening = false
    private(set) var canListen = false
    private(set) var fnSwitchesLayouts = false
    private(set) var fnAssigned: Bool?
    private(set) var selectionFailed = false
    var handlesFn: Bool { preferences.keyCode == 63 && shouldListen && listening }
    var shouldListen: Bool {
        let conflict = preferences.keyCode == 63 && fnAssigned == true
        return preferences.mode == .macBeyond && preferences.hasShortcut && canListen && !conflict
    }
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let centerBadge = LanguageBadge()
    private var feedback: Task<Void, Never>?
    private var pendingID: String?
    private var press = KeyboardPress()

    init() {
        let name = Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(layoutsChanged),
            name: name, object: nil)
    }

    @objc private func layoutsChanged(_ notification: Notification) {
        sources = KeyboardSource.enabled()
    }

    func configure(_ preferences: KeyboardPreferences) {
        cancelFeedback()
        let changingMode = self.preferences.mode != preferences.mode
        self.preferences = preferences
        if changingMode || preferences.hideSystemBadge != nil {
            applyIndicatorPreference()
        }
        press.cancel()
        selectionFailed = false
        refresh()
    }

    func configureGuide(_ preferences: ShortcutGuidePreferences) {
        guidePreferences = preferences
        guide.cancel()
        refresh()
    }

    func cancelGuide() { guide.cancel() }

    func openShortcutGuide() { guide.openFromMenu() }

    func refresh() {
        sources = KeyboardSource.enabled()
        systemIndicatorHidden = Self.readIndicatorHidden()
        canListen = CGPreflightListenEventAccess()
        let value =
            CFPreferencesCopyAppValue(
                "AppleFnUsageType" as CFString, "com.apple.HIToolbox" as CFString) as? NSNumber
        fnSwitchesLayouts = value?.intValue == 1
        fnAssigned = value.map { $0.intValue != 0 }

        guideHasAccessibility = AXIsProcessTrusted()
        if !guideHasAccessibility { guide.cancel() }
        if canListen && (shouldListen || guidePreferences.enabled) {
            start()
        } else {
            stop()
        }
    }

    func requestAccess() {
        _ = CGRequestListenEventAccess()
        refresh()
    }

    private func start() {
        guard tap == nil else { return }
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                eventsOfInterest: Self.eventMask,
                callback: { _, type, event, context in
                    if let context {
                        let switcher = Unmanaged<KeyboardSwitcher>.fromOpaque(context)
                            .takeUnretainedValue()
                        MainActor.assumeIsolated { switcher.handle(type, event: event) }
                    }
                    return Unmanaged.passUnretained(event)
                }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        else { return }
        tap = port
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        listening = CGEvent.tapIsEnabled(tap: port)
    }

    private func stop() {
        if let tap { CFMachPortInvalidate(tap) }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        tap = nil
        runLoopSource = nil
        listening = false
        press.cancel()
        guide.cancel()
    }

    private func handle(_ type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            press.cancel()
            guide.cancel()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard !ShortcutRecorder.isRecording else {
            guide.cancel()
            press.cancel()
            return
        }
        if guidePreferences.enabled && guideHasAccessibility {
            guide.handle(type, event: event, settings: guidePreferences)
        }
        if shouldListen {
            if guidePreferences.enabled && guideHasAccessibility && guide.consumedLayoutGesture {
                press.cancel()
            } else {
                handleLayoutSwitch(type, event: event)
            }
        }
    }

    private func handleLayoutSwitch(_ type: CGEventType, event: CGEvent) {
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let modifiers = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
            .intersection(Self.shortcutModifiers)
        if code != preferences.keyCode {
            if type != .keyUp { press.cancel() }
            return
        }
        let modifierFlag: CGEventFlags? =
            code == 63
            ? .maskSecondaryFn
            : Self.optionKeys.contains(code) ? .maskAlternate : nil
        if let flag = modifierFlag {
            guard modifierReleased(type, event: event, flag: flag, modifiers: modifiers)
            else { return }
        } else if type == .keyDown {
            beginShortcut(event, modifiers: modifiers)
            return
        } else if type != .keyUp {
            return
        }
        if press.release(at: event.timestamp, gesture: preferences.gesture) {
            selectNext()
        }
    }

    private func modifierReleased(
        _ type: CGEventType, event: CGEvent, flag: CGEventFlags,
        modifiers: NSEvent.ModifierFlags
    ) -> Bool {
        guard type == .flagsChanged else { return false }
        let flagModifiers = NSEvent.ModifierFlags(rawValue: UInt(flag.rawValue))
        let usesFnWithOption = flag != .maskSecondaryFn && event.flags.contains(.maskSecondaryFn)
        guard modifiers.subtracting(flagModifiers).isEmpty, !usesFnWithOption else {
            press.cancel()
            return false
        }
        // Device flags distinguish left and right Option when both are held.
        let optionSide: UInt64 = preferences.keyCode == 58 ? 0x20 : 0x40
        let isPressed =
            flag == .maskAlternate
            ? event.flags.rawValue & optionSide != 0
            : event.flags.contains(flag)
        if isPressed { press.start(at: event.timestamp) }
        return !isPressed
    }

    private func beginShortcut(_ event: CGEvent, modifiers: NSEvent.ModifierFlags) {
        guard modifiers.rawValue == UInt(clamping: preferences.modifiers),
            !event.flags.contains(.maskSecondaryFn)
        else {
            press.cancel()
            return
        }
        if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            press.start(at: event.timestamp)
        }
    }

    private func selectNext() {
        let pending = pendingID
        cancelFeedback(keepCenter: true)
        let sources = KeyboardSource.enabled()
        guard
            let id = preferences.nextSource(
                after: KeyboardSource.currentID, pending: pending, available: sources.map(\.id)),
            let source = sources.first(where: { $0.id == id })
        else {
            centerBadge.hide()
            return
        }
        selectionFailed = TISSelectInputSource(source.source) != noErr
        guard !selectionFailed else {
            centerBadge.hide()
            return
        }
        pendingID = id
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        feedback = Task {
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(15))
                guard !Task.isCancelled else { return }
                if KeyboardSource.currentID == id {
                    pendingID = nil
                    guard preferences.showsBadge else { return }
                    await showCenter(source.languageCode, pid: pid)
                    return
                }
            }
            pendingID = nil
            centerBadge.hide()
            selectionFailed = true
        }
    }

}

extension KeyboardSwitcher {
    func previewBadge() {
        guard preferences.showsBadge, pendingID == nil else { return }
        feedback?.cancel()
        feedback = Task {
            guard !Task.isCancelled else { return }
            await showCenter("EN", pid: nil)
        }
    }

    private func showCenter(_ code: String?, pid: pid_t?) async {
        guard preferences.showsBadge, let code,
            centerBadge.showCentered(
                code, pid: pid, opacity: preferences.badgeOpacity, scale: preferences.badgeScale)
        else {
            centerBadge.hide()
            return
        }
        try? await Task.sleep(for: .milliseconds(preferences.holdMilliseconds))
        if !Task.isCancelled { await centerBadge.fade() }
    }

    private func cancelFeedback(keepCenter: Bool = false) {
        if !keepCenter { centerBadge.hide() }
        feedback?.cancel()
        feedback = nil
        pendingID = nil
    }
}

extension KeyboardSwitcher {
    private static let indicatorKey = "TSMLanguageIndicatorEnabled"

    private static func readIndicatorHidden() -> Bool {
        (SystemQuickActions.systemPreference(indicatorKey) as? NSNumber)?.boolValue == false
    }

    private func applyIndicatorPreference() {
        let hidden = preferences.hidesSystemBadge
        indicatorUpdateFailed = false
        guard Self.readIndicatorHidden() != hidden else { return }
        CFPreferencesSetValue(
            Self.indicatorKey as CFString, hidden ? kCFBooleanFalse : nil,
            kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let synced = CFPreferencesSynchronize(
            kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        indicatorUpdateFailed = !synced || Self.readIndicatorHidden() != hidden
    }
}

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics

struct KeyboardSource: Identifiable {
    let source: TISInputSource

    var id: String { property(kTISPropertyInputSourceID) }
    var name: String { property(kTISPropertyLocalizedName) }

    private func property(_ key: CFString) -> String {
        guard let value = TISGetInputSourceProperty(source, key) else { return "" }
        return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
    }

    static func enabled() -> [Self] {
        let category = kTISPropertyInputSourceCategory as String
        let selectable = kTISPropertyInputSourceIsSelectCapable as String
        let enabled = kTISPropertyInputSourceIsEnabled as String
        guard let keyboard = kTISCategoryKeyboardInputSource else { return [] }
        let yes = true
        let filter = [category: keyboard, selectable: yes, enabled: yes] as CFDictionary
        guard let values = TISCreateInputSourceList(filter, false)?.takeRetainedValue(),
            let sources = values as? [TISInputSource]
        else { return [] }
        return sources.map(Self.init).filter { !$0.id.isEmpty }
    }
}

@MainActor
@Observable
final class KeyboardSwitcher {
    private static let optionKeys: Set<Int> = [58, 61]
    static let shortcutModifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
    private static let eventMask: CGEventMask =
        (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        | (1 << CGEventType.flagsChanged.rawValue)

    private(set) var preferences = KeyboardPreferences()
    private(set) var guidePreferences = ShortcutGuidePreferences()
    private(set) var guideHasAccessibility = false
    private let guide = ShortcutGuide()
    var isRecordingShortcut = false
    private(set) var sources: [KeyboardSource] = []
    private(set) var listening = false
    private(set) var canListen = false
    private(set) var fnAssigned: Bool?
    private(set) var selectionFailed = false
    var shouldListen: Bool {
        preferences.enabled && canListen && !(preferences.keyCode == 63 && fnAssigned == true)
    }
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var press = KeyboardPress()

    func configure(_ preferences: KeyboardPreferences) {
        self.preferences = preferences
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

    func trackActiveApps() { guide.trackActiveApps() }

    func openShortcutGuide() { guide.openFromMenu() }

    func refresh() {
        sources = KeyboardSource.enabled()
        canListen = CGPreflightListenEventAccess()
        let value =
            CFPreferencesCopyAppValue(
                "AppleFnUsageType" as CFString, "com.apple.HIToolbox" as CFString) as? NSNumber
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
        guard !isRecordingShortcut else {
            press.cancel()
            return
        }
        if guidePreferences.enabled && guideHasAccessibility {
            guide.handle(type, event: event, settings: guidePreferences)
        }
        if shouldListen { handleLayoutSwitch(type, event: event) }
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
        let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
        let sources = KeyboardSource.enabled()
        guard
            let id = preferences.nextSource(
                after: current.map { KeyboardSource(source: $0).id }, available: sources.map(\.id)),
            let source = sources.first(where: { $0.id == id })
        else { return }
        selectionFailed = TISSelectInputSource(source.source) != noErr
    }
}

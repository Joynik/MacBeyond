import AppKit
import ApplicationServices
import SwiftUI

@MainActor @Observable
final class CleaningMode {
    private(set) var mode: QuickAction?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var windows: [NSWindow] = []
    private var exit = CleaningExitGesture()

    func toggle(_ selection: QuickAction, language: AppLanguage) throws {
        if mode == selection {
            stop()
            return
        }
        guard AXIsProcessTrusted() else { throw QuickActionError.accessibility }
        if mode != nil { stop() }
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(
            CGEventMask(1) << NSEvent.EventType.systemDefined.rawValue
        ) { $0 | (1 << $1.rawValue) }
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask,
                callback: { _, type, event, context in
                    guard let context else { return Unmanaged.passUnretained(event) }
                    return MainActor.assumeIsolated {
                        Unmanaged<CleaningMode>.fromOpaque(context).takeUnretainedValue().filter(
                            type, event)
                    }
                }, userInfo: Unmanaged.passUnretained(self).toOpaque()
            ), let runLoopSource = CFMachPortCreateRunLoopSource(nil, port, 0)
        else { throw QuickActionError.accessibility }
        tap = port
        source = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        guard CGEvent.tapIsEnabled(tap: port) else {
            stop()
            throw QuickActionError.accessibility
        }
        mode = selection
        windows =
            (selection == .cleanDisplay ? NSScreen.screens : Array(NSScreen.screens.prefix(1)))
            .map { makeWindow(on: $0, selection: selection, language: language) }
    }

    private func filter(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            stop()
            return Unmanaged.passUnretained(event)
        }
        let key = event.getIntegerValueField(.keyboardEventKeycode)
        if type == .flagsChanged, key == 54 || key == 55 {
            if exit.update(pressed: event.flags.contains(.maskCommand), at: event.timestamp) {
                stop()
            }
        } else if type == .keyDown || type == .flagsChanged {
            exit.interrupt()
        }
        return nil
    }

    private func stop() {
        if let tap { CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        mode = nil
        exit = CleaningExitGesture()
        for window in windows { window.orderOut(nil) }
        windows = []
    }

    private func makeWindow(
        on screen: NSScreen, selection: QuickAction, language: AppLanguage
    ) -> NSWindow {
        let frame =
            selection == .cleanDisplay
            ? screen.frame
            : NSRect(
                x: screen.visibleFrame.midX - 235, y: screen.visibleFrame.midY - 43,
                width: 470, height: 86
            )
        let panel = NSPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
            defer: false)
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.ignoresMouseEvents = selection == .cat
        panel.contentView = NSHostingView(
            rootView: VStack(spacing: 6) {
                Text(language.text(selection.rawValue)).font(.headline)
                Text(language.text("Press Command five times to exit.")).foregroundStyle(.secondary)
            }
            .padding(18)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(selection == .cleanDisplay ? Color.black : Color.clear)
            .preferredColorScheme(.dark))
        panel.orderFrontRegardless()
        return panel
    }
}

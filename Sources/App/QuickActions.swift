import AppKit
import IOKit.pwr_mgt
import SwiftUI

enum QuickAction: String, Identifiable {
    case restartFinder = "Restart Finder…"
    case restartDock = "Restart Dock…"
    case activityMonitor = "Open Activity Monitor"
    case shortcuts = "Show Keyboard Shortcuts"
    case darkMode = "Dark Mode"
    case trueTone = "True Tone"
    case grayscale = "Grayscale Mode"
    case nightShift = "Night Shift"
    case lowPower = "Low Power Mode"
    case awake = "Keep Awake"
    case corners = "Hot Corners"
    case functionKeys = "Use F1–F12 as Standard Function Keys"
    case muteSound = "Mute Sound"
    case muteMicrophone = "Mute Microphone"
    case sleepDisplay = "Sleep Display"
    case cat = "Clean Keyboard (Cat Mode)"
    case cleanDisplay = "Clean Displays"
    case emptyTrash = "Empty Trash…"
    case eject = "Eject External Disks…"
    case quitAll = "Quit All Apps"
    case quitOthers = "Quit Other Apps"
    case clearAll = "Clear All Notifications"
    case clearVisible = "Clear Visible Notifications"
    case hideAll = "Hide All Windows"
    case minimizeAll = "Minimize All Windows"
    case minimizeOthers = "Minimize Other Apps’ Windows"
    case restore = "Restore Minimized Windows"
    case minimizeActive = "Minimize Active App’s Windows"

    var id: String { rawValue }

    var isToggle: Bool {
        switch self {
        case .darkMode, .trueTone, .grayscale, .nightShift, .lowPower, .awake, .corners,
            .functionKeys, .muteSound, .muteMicrophone, .cat, .cleanDisplay:
            true
        default: false
        }
    }

    func menuTitle(active: Bool) -> String {
        switch self {
        case .darkMode: active ? "Switch to Light Mode" : "Switch to Dark Mode"
        case .muteSound: active ? "Unmute Sound" : rawValue
        case .muteMicrophone: active ? "Unmute Microphone" : rawValue
        default: rawValue
        }
    }

    func icon(active: Bool = false) -> String {
        switch self {
        case .darkMode: active ? "sun.max" : "moon"
        case .muteSound: active ? "speaker.wave.2" : "speaker.slash"
        case .muteMicrophone: active ? "mic" : "mic.slash"
        default: Self.icons[self, default: "bolt"]
        }
    }

    private static let icons: [Self: String] = [
        .restartFinder: "face.smiling",
        .restartDock: "dock.rectangle",
        .activityMonitor: "waveform.path.ecg",
        .shortcuts: "keyboard",
        .trueTone: "sun.horizon",
        .grayscale: "circle.lefthalf.filled",
        .nightShift: "moon.stars",
        .lowPower: "battery.25percent",
        .awake: "cup.and.saucer",
        .corners: "viewfinder",
        .functionKeys: "function",
        .sleepDisplay: "display",
        .cat: "keyboard.badge.ellipsis",
        .cleanDisplay: "sparkles",
        .emptyTrash: "trash",
        .eject: "eject",
        .quitAll: "power",
        .quitOthers: "power.circle",
        .clearAll: "bell.slash",
        .clearVisible: "bell.badge.slash",
        .hideAll: "eye.slash",
        .minimizeAll: "arrow.down.right.and.arrow.up.left",
        .minimizeOthers: "rectangle.on.rectangle.slash",
        .restore: "arrow.up.left.and.arrow.down.right",
        // swiftlint:disable:next trailing_comma
        .minimizeActive: "minus.rectangle",
    ]

    private static let windowActions: [Self] =
        [.hideAll, .minimizeAll, .minimizeOthers, .restore, .minimizeActive]

    static let groups: [(String, [Self])] =
        [("Keyboard", [.shortcuts, .functionKeys])]
        + [
            (
                "Display and Desktop",
                [.darkMode, .trueTone, .grayscale, .nightShift, .corners, .sleepDisplay]
            )
        ]
        + [("Power", [.lowPower, .awake]), ("Sound", [.muteSound, .muteMicrophone])]
        + [("Cleaning", [.cat, .cleanDisplay, .emptyTrash, .eject])]
        + [
            (
                "Applications",
                [.activityMonitor, .quitAll, .quitOthers, .restartFinder, .restartDock]
            )
        ]
        + [("Windows", windowActions)]
        + [("Notifications", [.clearAll, .clearVisible])]
}

@MainActor @Observable
final class QuickActions {
    private(set) var hidden: Set<String>
    private var order: QuickActionOrder

    var groups: [(String, [QuickAction])] {
        let defaults = QuickAction.groups
        let byName = Dictionary(uniqueKeysWithValues: defaults)
        let names = QuickActionOrder.ordered(defaults.map(\.0), using: order.groups)
        return names.map { name in
            let ids = QuickActionOrder.ordered(
                (byName[name] ?? []).map(\.id), using: order.commands[name] ?? [])
            return (name, ids.compactMap(QuickAction.init(rawValue:)))
        }
    }
    private var systemStates: [QuickAction: Bool] = [:]
    private let cleaning = CleaningMode()
    private var assertion: IOPMAssertionID = 0
    private var isExecuting = false
    private var previousApp: NSRunningApplication?
    private var menuObserver: NSObjectProtocol?
    private var observer: NSObjectProtocol?

    init() {
        let preferences = PreferencesStore.shared.current
        hidden = Set(preferences.hiddenQuickActions ?? [])
        order = (preferences.quickActionOrder ?? QuickActionOrder()).withSeparateWindowGroups()
        previousApp = NSWorkspace.shared.frontmostApplication
        refreshSystemStates()
        menuObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let menu = note.object as? NSMenu, menu.supermenu == nil else { return }
            MainActor.assumeIsolated { self?.refreshSystemStates() }
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication,
                app.processIdentifier != ProcessInfo.processInfo.processIdentifier
            else { return }
            MainActor.assumeIsolated { self?.previousApp = app }
        }
    }

    func show(_ action: QuickAction, enabled: Bool) throws {
        var updated = hidden
        if enabled { updated.remove(action.id) } else { updated.insert(action.id) }
        try PreferencesStore.shared.update { $0.hiddenQuickActions = updated.sorted() }
        hidden = updated
        refreshSystemStates()
    }

    func moveGroup(_ source: String, to target: String, after: Bool) throws {
        let current = groups.map(\.0)
        let moved = QuickActionOrder.moving(source, relativeTo: target, after: after, in: current)
        if moved != current { try saveOrder { $0.groups = moved } }
    }

    func moveCommand(_ source: String, to target: String, after: Bool, in group: String) throws {
        guard let commands = groups.first(where: { $0.0 == group })?.1 else { return }
        let current = commands.map(\.id)
        let moved = QuickActionOrder.moving(source, relativeTo: target, after: after, in: current)
        if moved != current { try saveOrder { $0.commands[group] = moved } }
    }

    private func saveOrder(_ update: (inout QuickActionOrder) -> Void) throws {
        let next = try PreferencesStore.shared.update { preferences in
            var updated = (preferences.quickActionOrder ?? QuickActionOrder())
                .withSeparateWindowGroups()
            update(&updated)
            preferences.quickActionOrder = updated
        }
        order = next.quickActionOrder ?? QuickActionOrder()
    }

    func state(_ action: QuickAction) -> Bool? {
        switch action {
        case .awake: return assertion != 0
        case .cat, .cleanDisplay: return cleaning.mode == action
        default: return systemStates[action]
        }
    }

    private func refreshSystemStates() {
        let values = QuickAction.groups.flatMap { $0.1 }.filter {
            $0.isToggle && !hidden.contains($0.id) && ![.awake, .cat, .cleanDisplay].contains($0)
        }
        let updated = Dictionary(
            uniqueKeysWithValues: values.compactMap { action in
                SystemQuickActions.state(action).map { (action, $0) }
            })
        if updated != systemStates { systemStates = updated }
    }

    func run(_ action: QuickAction, keyboard: KeyboardSwitcher, language: AppLanguage) async {
        if action == .shortcuts {
            keyboard.openShortcutGuide()
            return
        }
        guard !isExecuting else { return }
        isExecuting = true
        defer {
            isExecuting = false
            refreshSystemStates()
        }
        do {
            switch action {
            case .awake: try toggleAwake()
            case .cat, .cleanDisplay: try cleaning.toggle(action, language: language)
            case .quitAll, .quitOthers, .hideAll, .minimizeAll, .minimizeOthers, .restore,
                .minimizeActive:
                try WindowQuickActions.run(action, active: previousApp)
            default: try await SystemQuickActions.run(action, language: language)
            }
        } catch {
            ErrorLog.record(action.rawValue, error)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = language.text(action.rawValue)
            alert.informativeText = language.text(
                (error as? QuickActionError)?.key ?? "Quick Action Failed")
            NSApp.activate()
            alert.runModal()
        }
    }

    private func toggleAwake() throws {
        if assertion != 0 {
            guard IOPMAssertionRelease(assertion) == kIOReturnSuccess else {
                throw QuickActionError.failed
            }
            assertion = 0
        } else {
            var newAssertion: IOPMAssertionID = 0
            guard
                IOPMAssertionCreateWithName(
                    kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                    IOPMAssertionLevel(kIOPMAssertionLevelOn), "MacBeyond Keep Awake" as CFString,
                    &newAssertion
                ) == kIOReturnSuccess
            else { throw QuickActionError.failed }
            assertion = newAssertion
        }
    }
}

enum QuickActionError: Error {
    case failed, accessibility, unavailable
    var key: String {
        switch self {
        case .failed: "Quick Action Failed"
        case .accessibility: "Quick Action Requires Accessibility"
        case .unavailable: "Quick Action Unavailable"
        }
    }
}

struct QuickActionsMenu: View {
    let actions: QuickActions
    let keyboard: KeyboardSwitcher
    let language: AppLanguage

    var body: some View {
        ForEach(actions.groups, id: \.0) { _, group in
            let visible = group.filter { !actions.hidden.contains($0.id) }
            if !visible.isEmpty {
                Divider()
                ForEach(visible) { action in
                    commandRow(action)
                }
            }
        }
    }

    @ViewBuilder
    private func commandRow(_ action: QuickAction) -> some View {
        let active = actions.state(action) == true
        let title = LocalizedStringKey(action.menuTitle(active: active))
        if action.isToggle && action.menuTitle(active: true) == action.rawValue {
            Toggle(isOn: Binding(get: { active }, set: { _ in run(action) })) {
                Label(title, systemImage: action.icon(active: active)).labelStyle(.titleAndIcon)
            }
        } else {
            Button {
                run(action)
            } label: {
                Label(title, systemImage: action.icon(active: active)).labelStyle(.titleAndIcon)
            }
        }
    }

    private func run(_ action: QuickAction) {
        Task { await actions.run(action, keyboard: keyboard, language: language) }
    }
}

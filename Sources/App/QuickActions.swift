import AppKit
import SwiftUI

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
    let awake = KeepAwake()
    private(set) var availability = ActionAvailability()
    private var menuObserver: NSObjectProtocol?

    init() {
        let preferences = PreferencesStore.shared.current
        hidden = Set(preferences.hiddenQuickActions ?? [])
        order = (preferences.quickActionOrder ?? QuickActionOrder()).withSeparateWindowGroups()
        refreshSystemStates()
        menuObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let menu = note.object as? NSMenu, menu.supermenu == nil else { return }
            MainActor.assumeIsolated { self?.refreshSystemStates() }
        }
    }

    func refresh(_ preferences: Preferences) {
        hidden = Set(preferences.hiddenQuickActions ?? [])
        order = (preferences.quickActionOrder ?? QuickActionOrder()).withSeparateWindowGroups()
    }

    func show(_ action: QuickAction, enabled: Bool) throws {
        try PreferencesStore.shared.update { $0.setQuickAction(action.id, enabled: enabled) }
        refreshSystemStates()
    }

    func moveGroup(_ source: String, to target: String, after: Bool) throws {
        try saveOrder { order in
            let current = QuickActionOrder.ordered(QuickAction.groups.map(\.0), using: order.groups)
            order.groups = QuickActionOrder.moving(
                source, relativeTo: target, after: after, in: current)
        }
    }

    func moveCommand(_ source: String, to target: String, after: Bool, in group: String) throws {
        guard let commands = QuickAction.groups.first(where: { $0.0 == group })?.1 else { return }
        try saveOrder { order in
            let current = QuickActionOrder.ordered(
                commands.map(\.id), using: order.commands[group] ?? [])
            order.commands[group] = QuickActionOrder.moving(
                source, relativeTo: target, after: after, in: current)
        }
    }

    private func saveOrder(_ update: (inout QuickActionOrder) -> Void) throws {
        try PreferencesStore.shared.update { preferences in
            var updated = (preferences.quickActionOrder ?? QuickActionOrder())
                .withSeparateWindowGroups()
            update(&updated)
            preferences.quickActionOrder = updated
        }
    }

    func state(_ action: QuickAction) -> Bool? {
        switch action {
        case .awake: return awake.active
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

    func run(
        _ action: QuickAction, keyboard: KeyboardSwitcher, language: AppLanguage,
        minutes: Int? = nil
    ) async {
        if action == .shortcuts {
            keyboard.openShortcutGuide()
            return
        }
        do {
            guard availability.begin(action) else { throw QuickActionError.busy }
            defer {
                availability.end(action)
                refreshSystemStates()
            }
            switch action {
            case .awake:
                if let minutes {
                    try awake.start(minutes: minutes)
                } else if awake.active {
                    try awake.stop()
                } else {
                    try awake.start()
                }
            case .cat, .cleanDisplay: try cleaning.toggle(action, language: language)
            case .quitAll, .quitOthers, .hideAll, .minimizeAll, .minimizeOthers, .restore,
                .minimizeActive:
                try WindowQuickActions.run(action, active: ExternalApplication.shared.current)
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

}

struct QuickActionsMenu: View {
    let actions: QuickActions
    let keyboard: KeyboardSwitcher
    let language: AppLanguage

    var body: some View {
        ForEach(actions.groups, id: \.0) { _, group in
            let visible = group.filter {
                !actions.hidden.contains($0.id) || ($0 == .awake && actions.awake.active)
            }
            if !visible.isEmpty {
                Divider()
                ForEach(visible) { action in
                    commandRow(action).disabled(actions.availability.busy(action))
                }
            }
        }
    }

    @ViewBuilder
    private func commandRow(_ action: QuickAction) -> some View {
        let active = actions.state(action) == true
        let title = LocalizedStringKey(action.menuTitle(active: active))
        if action == .awake {
            awakeMenu
        } else if action.isToggle && action.menuTitle(active: true) == action.rawValue {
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

    private var awakeMenu: some View {
        let awake = actions.awake
        return Menu {
            if awake.active {
                Button("Stop Keeping Awake", systemImage: "stop.circle") { run(.awake) }
            } else {
                Button("Until Turned Off") { run(.awake) }
            }
            Divider()
            ForEach([15, 30, 60], id: \.self) { minutes in
                Button(String(format: language.text("%d min"), minutes)) {
                    Task {
                        await actions.run(
                            .awake, keyboard: keyboard, language: language, minutes: minutes)
                    }
                }
            }
        } label: {
            let suffix =
                awake.remainingMinutes.map { " · " + String(format: language.text("%d min"), $0) }
                ?? ""
            Label(
                language.text("Keep Awake") + suffix,
                systemImage: awake.active ? "checkmark.circle" : "cup.and.saucer")
        }
    }

    private func run(_ action: QuickAction) {
        Task { await actions.run(action, keyboard: keyboard, language: language) }
    }
}

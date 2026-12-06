import ServiceManagement
import SwiftUI

@main
struct MacBeyondApp: App {
    @NSApplicationDelegateAdaptor(FinderActions.self) private var finderActions
    @State private var language = Preferences.load().language ?? .system
    var body: some Scene {
        MenuBarExtra {
            Group {
                SettingsMenu()
                QuickActionsMenu(
                    actions: finderActions.quickActions, keyboard: finderActions.keyboard,
                    language: language)
            }
            .environment(\.locale, language.locale)
        } label: {
            Image("MacBeyondGlyph").renderingMode(.template).accessibilityLabel("MacBeyond")
        }
        Settings {
            SettingsView(
                language: $language, folderAccess: finderActions.folderAccess,
                keyboard: finderActions.keyboard, quickActions: finderActions.quickActions,
                hotkeys: finderActions.hotkeys
            )
            .environment(\.locale, language.locale)
        }
    }
}

private enum SettingsSection: CaseIterable {
    case general, finder, keyboard, quickActions, hotkeys, permissions

    var title: String {
        switch self {
        case .general: "General"
        case .finder: "Finder"
        case .keyboard: "Keyboard"
        case .quickActions: "Quick Actions"
        case .hotkeys: "Hotkeys"
        case .permissions: "Permissions"
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .finder: "folder"
        case .keyboard: "keyboard"
        case .quickActions: "bolt"
        case .hotkeys: "command"
        case .permissions: "lock.shield"
        }
    }

    var searchTerms: [String] {
        switch self {
        case .general:
            ["Launch at Login", "Open Login Items", "Language"]
                + ["Appearance", "Theme", "Liquid Glass"]
        case .finder:
            ["Create Menu", "Presets", "Add Preset…", "Extension", "Icon", "Finder Extension"]
                + ["Open in Terminal", "Default Terminal", "Warp", "Rex", "cmux"]
                + ["Terminal (macOS)", "Copy Path", "Finder Menu Order"]
                + FinderMenuAction.allCases.map(\.title)
        case .keyboard:
            ["Switch Keyboard Layouts", "Shortcut", "Input Sources", "Fn / Globe"]
                + ["Shortcut Guide", "Keyboard Shortcuts", "Activation Key"]
        case .quickActions:
            QuickAction.groups.flatMap { [$0.0] + $0.1.map(\.rawValue) }
        case .hotkeys: HotkeyCommand.all.map(\.title)
        case .permissions:
            ["Finder Extension", "Accessibility", "Files and Folders", "finder.rename.help"]
        }
    }

    func matches(_ query: String, language: AppLanguage) -> Bool {
        query.isEmpty
            || ([title] + searchTerms).contains {
                language.text($0).localizedStandardContains(query)
            }
    }
}

private struct SettingsMenu: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Menu {
            Button("Settings…") {
                NSApp.setActivationPolicy(.regular)
                NSApp.activate()
                openSettings()
                DispatchQueue.main.async { SettingsWindowObserver.reveal() }
            }
            Button("About MacBeyond") {
                NSApp.orderFrontStandardAboutPanel(nil)
                NSApp.activate()
            }
            Button("Quit") { NSApp.terminate(nil) }
        } label: {
            Text(verbatim: "⋯")
                .accessibilityLabel("App Menu")
        }
    }
}

extension SettingsTheme {
    fileprivate var title: LocalizedStringKey {
        switch self {
        case .system: "System Appearance"
        case .light: "Light Appearance"
        case .dark: "Dark Appearance"
        }
    }

    fileprivate var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

private struct SettingsView: View {
    @Binding var language: AppLanguage
    let folderAccess: FolderAccess
    let keyboard: KeyboardSwitcher
    let quickActions: QuickActions
    let hotkeys: CommandHotkeys
    @State private var theme = Preferences.load().theme ?? .system
    @State private var liquidGlass = Preferences.load().liquidGlass ?? true
    @State private var section = SettingsSection.general
    @State private var search = ""
    @State private var sidebarVisible = true
    @State private var back: [SettingsSection] = []
    @State private var forward: [SettingsSection] = []

    private var results: [SettingsSection] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return SettingsSection.allCases.filter { $0.matches(query, language: language) }
    }

    private var displayedSection: SettingsSection? {
        results.contains(section) ? section : results.first
    }

    var body: some View {
        HStack(spacing: 0) {
            if sidebarVisible {
                sidebar
                Divider()
            }
            Group {
                if let displayedSection {
                    settings(for: displayedSection)
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .clipped()
        .background {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea(.container, edges: .top)
        }
        .frame(minWidth: 730, idealWidth: 810, minHeight: 520, idealHeight: 600)
        .background {
            SettingsWindowChrome {
                header
                    .environment(\.locale, language.locale)
            }
        }
        .preferredColorScheme(theme.colorScheme)
    }

    private var header: some View {
        HStack(spacing: 10) {
            navigationControls
            Text("MacBeyond Settings")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 8)
        .fixedSize()
    }

    private var sidebar: some View {
        VStack(spacing: 15) {
            searchField
            List(
                results,
                id: \.self,
                selection: Binding(
                    get: { displayedSection },
                    set: { if let selection = $0 { navigate(to: selection) } }
                )
            ) { item in
                Label {
                    Text(language.text(item.title))
                } icon: {
                    Image(systemName: item.icon)
                        .foregroundStyle(section == item ? Color.primary : Color.accentColor)
                }
                .tag(item)
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .accessibilityLabel("Settings Sections")
        }
        .frame(width: 210)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var navigationControls: some View {
        HStack(spacing: 2) {
            toolbarButton("Toggle Sidebar", icon: "sidebar.left") {
                sidebarVisible.toggle()
            }
            toolbarButton("Go Back", icon: "chevron.left") {
                guard let previous = back.popLast() else { return }
                forward.append(section)
                section = previous
                search = ""
            }
            .disabled(back.isEmpty)
            toolbarButton("Go Forward", icon: "chevron.right") {
                guard let next = forward.popLast() else { return }
                back.append(section)
                section = next
                search = ""
            }
            .disabled(forward.isEmpty)
        }
        .padding(.horizontal, 3)
        .glassEffect(liquidGlass ? .regular : .identity, in: Capsule())
        .background {
            if !liquidGlass { Capsule().fill(.quaternary) }
        }
    }

    private func toolbarButton(
        _ title: LocalizedStringKey, icon: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .labelStyle(.iconOnly)
                .frame(width: 28, height: 25)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(Text(title))
    }

    private func navigate(to selection: SettingsSection) {
        guard selection != section else { return }
        back.append(section)
        forward.removeAll()
        section = selection
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search Settings", text: $search)
                .textFieldStyle(.plain)
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Clear Search")
            }
        }
        .padding(8)
        .glassEffect(liquidGlass ? .regular : .identity, in: Capsule())
        .background {
            if !liquidGlass { Capsule().fill(.quaternary) }
        }
        .padding([.horizontal, .top], 10)
    }

    @ViewBuilder
    private func settings(for section: SettingsSection) -> some View {
        switch section {
        case .general:
            GeneralSettings(language: $language, theme: $theme, liquidGlass: $liquidGlass)
        case .finder: FinderSettings(language: language)
        case .keyboard: KeyboardSettings(switcher: keyboard, language: language)
        case .quickActions: QuickActionsSettings(actions: quickActions)
        case .hotkeys:
            CommandHotkeySettings(hotkeys: hotkeys, keyboard: keyboard, language: language)
        case .permissions: PermissionSettings(folderAccess: folderAccess)
        }
    }
}

private struct GeneralSettings: View {
    @Binding var language: AppLanguage
    @Binding var theme: SettingsTheme
    @Binding var liquidGlass: Bool
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var error: String?

    var body: some View {
        Form {
            Section("Startup") {
                Toggle(
                    isOn: Binding(
                        get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                        set: setLogin
                    )
                ) {
                    Label("Launch at Login", systemImage: "power")
                }
                .toggleStyle(.switch)
                if loginStatus == .requiresApproval {
                    Button("Open Login Items", systemImage: "arrow.up.right.square") {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                }
            }
            Section("Language") {
                Picker(
                    "Interface Language", selection: Binding(get: { language }, set: setLanguage)
                ) {
                    Text("System Language").tag(AppLanguage.system)
                    Text(verbatim: "English").tag(AppLanguage.english)
                    Text(verbatim: "Русский").tag(AppLanguage.russian)
                    Text(verbatim: "Українська").tag(AppLanguage.ukrainian)
                }
            }
            Section("Appearance") {
                Picker(selection: Binding(get: { theme }, set: setTheme)) {
                    ForEach(SettingsTheme.allCases, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                } label: {
                    Label("Theme", systemImage: "circle.lefthalf.filled")
                }
                Toggle(isOn: Binding(get: { liquidGlass }, set: setGlass)) {
                    Label("Liquid Glass", systemImage: "sparkle")
                }
                .toggleStyle(.switch)
            }
            if let error { SettingsError(message: error) }
        }
        .formStyle(.grouped)
        .onAppear { loginStatus = SMAppService.mainApp.status }
    }

    private func setLanguage(_ selection: AppLanguage) {
        if savePreference({ $0.language = selection }) { language = selection }
    }

    private func setTheme(_ selection: SettingsTheme) {
        if savePreference({ $0.theme = selection }) { theme = selection }
    }

    private func setGlass(_ enabled: Bool) {
        if savePreference({ $0.liquidGlass = enabled }) { liquidGlass = enabled }
    }

    private func savePreference(_ update: (inout Preferences) -> Void) -> Bool {
        var preferences = Preferences.load()
        update(&preferences)
        do {
            try preferences.save()
            error = nil
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    private func setLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loginStatus = SMAppService.mainApp.status
    }
}

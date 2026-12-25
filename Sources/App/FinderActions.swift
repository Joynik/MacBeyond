import AppKit
import ApplicationServices
import Carbon.HIToolbox

@MainActor
@Observable
final class MenuPresence {
    var inserted = true
    var reopenCount = 0
}

@MainActor
final class FinderActions: NSObject, NSApplicationDelegate {
    let presence = MenuPresence()

    func applicationShouldHandleReopen(
        _ sender: NSApplication, hasVisibleWindows flag: Bool
    ) -> Bool {
        presence.inserted = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.presence.inserted = true
            self.presence.reopenCount += 1
        }
        return false
    }

    let keyboard = KeyboardSwitcher()
    let quickActions = QuickActions()
    let hotkeys = CommandHotkeys()
    let folderAccess = FolderAccess()
    private lazy var services = FinderServices(items: itemActions)
    private let itemActions = FinderItemActions()
    var operations: FileOperations { itemActions.operations }
    private var watcher: DispatchSourceFileSystemObject?

    private var servicesApplied: [String: Bool]?

    private func apply(_ preferences: Preferences) {
        if servicesApplied != preferences.finderOptions.serviceVisibility {
            if ServiceVisibility.start(preferences.finderOptions) {
                servicesApplied = preferences.finderOptions.serviceVisibility
            }
        }
        let layouts = preferences.keyboard ?? KeyboardPreferences()
        if layouts != keyboard.preferences { keyboard.configure(layouts) }
        let guide = preferences.shortcutGuide ?? ShortcutGuidePreferences()
        if guide != keyboard.guidePreferences { keyboard.configureGuide(guide) }
        quickActions.refresh(preferences)
        hotkeys.refresh(preferences)
        itemActions.cutShortcut.configure(preferences)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = services
        PreferencesStore.shared.didApply = { [weak self] preferences in self?.apply(preferences) }
        let defaults = UserDefaults.standard
        do {
            let theme = defaults.string(forKey: "settingsTheme").flatMap(
                SettingsTheme.init(rawValue:))
            try Preferences.migrate(
                theme: theme, liquidGlass: defaults.object(forKey: "settingsLiquidGlass") as? Bool)
            guard PreferencesStore.shared.reload() else { throw CocoaError(.fileReadCorruptFile) }
        } catch {
            ErrorPresenter.show(error, title: "Could Not Load Settings")
        }
        keyboard.refresh()
        _ = ExternalApplication.shared
        itemActions.cutShortcut.pasteHandler = { [weak self] revision in
            Task { await self?.pasteFile(revision: revision) }
        }
        itemActions.cutShortcut.commandHandler = { [weak self] event in
            self?.handleHotkey(event) ?? false
        }
        itemActions.cutShortcut.start()
        folderAccess.checkAll()
        do {
            try FileManager.default.createDirectory(
                at: FinderRequest.directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            let descriptor = open(FinderRequest.directory.path, O_EVTONLY)
            guard descriptor >= 0 else { throw CocoaError(.fileReadUnknown) }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: .write, queue: .main)
            source.setEventHandler { [weak self] in self?.handleRequests() }
            source.setCancelHandler { close(descriptor) }
            watcher = source
            source.resume()
            handleRequests()
        } catch {
            ErrorPresenter.show(error)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        PreferencesStore.shared.reload()
        keyboard.refresh()
        itemActions.cutShortcut.start()
    }

    private func pasteFile(revision: Int) async {
        do {
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
            else { return }
            let board = NSPasteboard.general
            guard revision == board.changeCount else { return }
            if FinderClipboardItem.offersCut(board) {
                try await itemActions.pasteInFinder(revision: revision)
                return
            }
            let folder = try FinderHotkeySelection.folder()
            guard board.changeCount == revision else { return }
            let payload = try FinderPaste.snapshot(board)
            guard board.changeCount == revision else { return }
            let language = PreferencesStore.shared.current.language ?? .system
            let item = try await Task.detached(priority: .userInitiated) {
                try payload.save(in: folder, language: language)
            }.value
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
            else { return }
            selectForRename(item, in: folder)
        } catch {
            ErrorPresenter.show(error, title: "Could Not Perform Finder Action")
        }
    }

    private func handleHotkey(_ event: CGEvent) -> Bool {
        guard let target = hotkeys.command(for: event, keyboard: keyboard)
        else {
            return false
        }
        if let action = target.quickAction {
            if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                Task {
                    await quickActions.run(
                        action, keyboard: keyboard,
                        language: PreferencesStore.shared.current.language ?? .system
                    )
                }
            }
            return true
        }

        guard let action = target.finderAction,
            let app = NSWorkspace.shared.frontmostApplication,
            app.bundleIdentifier == "com.apple.finder",
            itemActions.cutShortcut.finderFileViewIsFocused(pid: app.processIdentifier)
        else { return false }
        if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            let revision = NSPasteboard.general.changeCount
            Task { performFinderHotkey(action, revision: revision) }
        }
        return true
    }

    private func performFinderHotkey(_ action: FinderMenuAction, revision: Int) {
        let preferences = PreferencesStore.shared.current
        guard preferences.shows(action) else { return }
        do {
            let allowsFolder = action == .copyPath || action == .terminal
            let targets =
                action == .invertSelection
                ? [try FinderHotkeySelection.folder()]
                : try FinderHotkeySelection.urls(allowsFolder: allowsFolder)
            guard let url = targets.first else { return }
            switch action {
            case .copyPath:
                handle(
                    FinderRequest(
                        copyPath: true, additionalItems: Array(targets.dropFirst()),
                        clipboardRevision: revision, folder: url))
            case .terminal:
                guard targets.count == 1 else { return }
                handle(FinderRequest(terminal: preferences.terminal ?? .warp, folder: url))
            default:
                guard let command = FinderItemCommand.forSelection(action) else { return }
                handleItem(command, urls: targets, preferences: preferences, revision: revision)
            }
        } catch {
            ErrorPresenter.show(error, title: "Could Not Perform Finder Action")
        }
    }

    private var pending = Set<URL>()

    private func handleRequests() {
        do {
            let files = try FileManager.default.contentsOfDirectory(
                at: FinderRequest.directory, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles])
            for file in files where file.pathExtension == "json" && pending.insert(file).inserted {
                Task {
                    defer { pending.remove(file) }
                    do {
                        if let request = try await FinderRequest.readWithRetry({
                            try FinderRequest.consume(file)
                        }) {
                            handle(request)
                        }
                    } catch {
                        ErrorPresenter.show(error, title: "Could Not Perform Finder Action")
                    }
                }
            }
        } catch {
            ErrorPresenter.show(error, title: "Could Not Perform Finder Action")
        }
    }

}

extension FinderActions {
    private func handleExtra(_ request: FinderRequest, preferences: Preferences) {
        Task {
            do { try await itemActions.performExtra(request, preferences: preferences) } catch {
                ErrorPresenter.show(error, title: "Could Not Perform Finder Action")
            }
        }
    }

    private func handle(_ request: FinderRequest) {
        // Finder Sync reads its own configuration. Recheck permissions at receipt.
        guard let preferences = try? Preferences.read() else { return }
        if request.format != nil || request.applicationID != nil || request.toggleHidden == true {
            handleExtra(request, preferences: preferences)
            return
        }
        if let command = request.itemCommand {
            handleItem(
                command, urls: request.targets, preferences: preferences,
                revision: request.clipboardRevision)
            return
        }
        if request.copyPath == true {
            guard preferences.shows(.copyPath), request.targets.allSatisfy(\.isFileURL) else {
                return
            }
            do {
                try FinderClipboardItem.copyText(
                    request.targets.map(\.path).joined(separator: "\n"),
                    ifUnchanged: request.clipboardRevision)
            } catch {
                ErrorPresenter.show(error, title: "Could Not Copy Path")
            }
            return
        }
        if let terminal = request.terminal {
            guard preferences.shows(.terminal) else { return }
            Task {
                do {
                    try await TerminalLauncher.open(request.folder, in: terminal)
                } catch {
                    ErrorPresenter.show(error, title: "Could Not Open Terminal")
                }
            }
            return
        }
        create(request, preferences: preferences)
    }

    private func create(_ request: FinderRequest, preferences: Preferences) {
        guard preferences.creationEnabled,
            let preset = preferences.presets.first(where: {
                $0.id == request.presetID && $0.enabled
            }),
            request.folder.isFileURL
        else { return }
        do {
            let folder = try FinderFileTransfer.localDirectory(request.folder)
            let item = try CreateItem.run(
                preset, in: folder, language: preferences.language ?? .system)
            selectForRename(item, in: folder)
        } catch {
            ErrorPresenter.show(error)
        }
    }

    private func handleItem(
        _ command: FinderItemCommand, urls: [URL], preferences: Preferences, revision: Int? = nil
    ) {
        guard preferences.shows(command.menuAction), urls.allSatisfy(\.isFileURL) else { return }
        Task {
            do {
                try await itemActions.perform(command, urls: urls, revision: revision)
            } catch {
                ErrorPresenter.show(error, title: "Could Not Perform Finder Action")
            }
        }
    }

    private func selectForRename(_ item: URL, in folder: URL) {
        let workspace = NSWorkspace.shared
        guard workspace.selectFile(item.path, inFileViewerRootedAtPath: folder.path),
            AXIsProcessTrusted(), let finder = workspace.frontmostApplication,
            finder.bundleIdentifier == "com.apple.finder"
        else { return }
        for isDown in [true, false] {
            let event = CGEvent(
                keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Return), keyDown: isDown)
            event?.setIntegerValueField(.eventSourceUserData, value: TypingActions.renameMarker)
            event?.postToPid(finder.processIdentifier)
        }
    }

}

@MainActor
enum ErrorPresenter {
    static func show(
        _ error: Error, title: String = "Could not create the item", context: String? = nil
    ) {
        guard !(error is CancellationError) else { return }
        ErrorLog.record(context ?? title, error)
        let alert = NSAlert(error: error)
        alert.messageText = (PreferencesStore.shared.current.language ?? .system).text(
            title)
        if let partial = error as? FinderFileTransfer.PartialTransfer {
            alert.informativeText = [partial.errorDescription, partial.recoverySuggestion]
                .compactMap { $0 }.joined(separator: "\n")
        }
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

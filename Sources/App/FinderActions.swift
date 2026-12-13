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
    private var watcher: DispatchSourceFileSystemObject?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = services
        ServiceVisibility.start()
        let defaults = UserDefaults.standard
        do {
            let theme = defaults.string(forKey: "settingsTheme").flatMap(
                SettingsTheme.init(rawValue:))
            try Preferences.migrate(
                theme: theme, liquidGlass: defaults.object(forKey: "settingsLiquidGlass") as? Bool)
        } catch {
            presentError(error, title: "Could Not Load Settings")
        }
        let preferences = Preferences.load()
        keyboard.configure(preferences.keyboard ?? KeyboardPreferences())
        keyboard.configureGuide(preferences.shortcutGuide ?? ShortcutGuidePreferences())
        keyboard.trackActiveApps()
        itemActions.cutShortcut.pasteHandler = { [weak self] revision in
            Task { self?.pasteFile(revision: revision) }
        }
        itemActions.cutShortcut.commandHandler = { [weak self] event in
            self?.handleHotkey(event) ?? false
        }
        itemActions.refreshShortcut()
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
            presentError(error)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        keyboard.refresh()
        itemActions.refreshShortcut()
    }

    private func pasteFile(revision: Int) {
        do {
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
            else { return }
            let folder = try FinderHotkeySelection.folder()
            let board = NSPasteboard.general
            guard revision == board.changeCount else { return }
            let item = try FinderPaste.save(
                board, in: folder, language: Preferences.load().language ?? .system)
            selectForRename(item, in: folder)
        } catch {
            presentError(error, title: "Could Not Perform Finder Action")
        }
    }

    private func handleHotkey(_ event: CGEvent) -> Bool {
        guard !keyboard.isRecordingShortcut,
            let target = hotkeys.command(for: event, keyboard: keyboard)
        else {
            return false
        }
        if let action = target.quickAction {
            if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                Task {
                    await quickActions.run(
                        action, keyboard: keyboard, language: Preferences.load().language ?? .system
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
            Task { performFinderHotkey(action) }
        }
        return true
    }

    private func performFinderHotkey(_ action: FinderMenuAction) {
        let preferences = Preferences.load()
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
                        copyPath: true, additionalItems: Array(targets.dropFirst()), folder: url))
            case .terminal:
                guard targets.count == 1 else { return }
                handle(FinderRequest(terminal: preferences.terminal ?? .warp, folder: url))
            default:
                guard
                    let command = FinderItemCommand.allCases.first(where: {
                        $0.menuAction == action
                    })
                else { return }
                handleItem(command, urls: targets, preferences: preferences)
            }
        } catch {
            presentError(error, title: "Could Not Perform Finder Action")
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
                        presentError(error, title: "Could Not Perform Finder Action")
                    }
                }
            }
        } catch {
            presentError(error, title: "Could Not Perform Finder Action")
        }
    }

    private func handleExtra(_ request: FinderRequest, preferences: Preferences) {
        Task {
            do { try await itemActions.performExtra(request, preferences: preferences) } catch {
                presentError(error, title: "Could Not Perform Finder Action")
            }
        }
    }

    private func handle(_ request: FinderRequest) {
        let preferences = Preferences.load()
        if request.format != nil || request.applicationID != nil || request.toggleHidden == true {
            handleExtra(request, preferences: preferences)
            return
        }
        if let command = request.itemCommand {
            handleItem(command, urls: request.targets, preferences: preferences)
            return
        }
        if request.copyPath == true {
            guard preferences.shows(.copyPath), request.targets.allSatisfy(\.isFileURL) else {
                return
            }
            do {
                try FinderClipboardItem.copyText(
                    request.targets.map(\.path).joined(separator: "\n"))
            } catch {
                presentError(error, title: "Could Not Copy Path")
            }
            return
        }
        if let terminal = request.terminal {
            guard preferences.shows(.terminal) else { return }
            Task {
                do {
                    try await TerminalLauncher.open(request.folder, in: terminal)
                } catch {
                    presentError(error, title: "Could Not Open Terminal")
                }
            }
            return
        }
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
            presentError(error)
        }
    }

    private func handleItem(_ command: FinderItemCommand, urls: [URL], preferences: Preferences) {
        guard preferences.shows(command.menuAction), urls.allSatisfy(\.isFileURL) else { return }
        Task {
            do {
                try await itemActions.perform(command, urls: urls)
            } catch {
                presentError(error, title: "Could Not Perform Finder Action")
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

    private func presentError(_ error: Error, title: String = "Could not create the item") {
        ErrorLog.record(title, error)
        let alert = NSAlert(error: error)
        alert.messageText = (Preferences.load().language ?? .system).text(
            title)
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

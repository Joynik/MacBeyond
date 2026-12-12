import AppKit
import ApplicationServices
import Carbon.HIToolbox

@MainActor
final class FinderActions: NSObject, NSApplicationDelegate {
    let keyboard = KeyboardSwitcher()
    let quickActions = QuickActions()
    let hotkeys = CommandHotkeys()
    let folderAccess = FolderAccess()
    private let itemActions = FinderItemActions()
    private var watcher: DispatchSourceFileSystemObject?

    func applicationDidFinishLaunching(_ notification: Notification) {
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
            guard let url = try FinderHotkeySelection.url(allowsFolder: allowsFolder) else {
                return
            }
            switch action {
            case .copyPath: handle(FinderRequest(copyPath: true, folder: url))
            case .terminal:
                handle(FinderRequest(terminal: preferences.terminal ?? .warp, folder: url))
            default:
                guard
                    let command = FinderItemCommand.allCases.first(where: {
                        $0.menuAction == action
                    })
                else { return }
                handleItem(command, url: url, preferences: preferences)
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

    private func handle(_ request: FinderRequest) {
        let preferences = Preferences.load()
        if let command = request.itemCommand {
            handleItem(command, url: request.folder, preferences: preferences)
            return
        }
        if request.copyPath == true {
            guard preferences.shows(.copyPath), request.folder.isFileURL else { return }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            if !pasteboard.setString(request.folder.path, forType: .string) {
                presentError(CocoaError(.fileWriteUnknown), title: "Could Not Copy Path")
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
        let folder = request.folder.resolvingSymlinksInPath()
        let path = folder.path
        let cloudPaths = ["/Library/CloudStorage", "/Library/Mobile Documents"]
        guard !cloudPaths.contains(where: { path.hasSuffix($0) || path.contains($0 + "/") }),
            let info = try? folder.resourceValues(forKeys: [.volumeIsLocalKey, .isDirectoryKey]),
            info.volumeIsLocal == true, info.isDirectory == true
        else { return }

        do {
            let item = try CreateItem.run(
                preset, in: folder, language: preferences.language ?? .system)
            selectForRename(item, in: folder)
        } catch {
            presentError(error)
        }
    }

    private func handleItem(_ command: FinderItemCommand, url: URL, preferences: Preferences) {
        guard preferences.shows(command.menuAction), url.isFileURL else { return }
        Task {
            do {
                try await itemActions.perform(command, url: url)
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
            CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Return), keyDown: isDown)?
                .postToPid(finder.processIdentifier)
        }
    }

    private func presentError(_ error: Error, title: String = "Could not create the item") {
        let alert = NSAlert(error: error)
        alert.messageText = (Preferences.load().language ?? .system).text(
            title)
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

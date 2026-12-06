import AppKit
import ApplicationServices
import Carbon.HIToolbox

@MainActor
final class FinderActions: NSObject, NSApplicationDelegate {
    let keyboard = KeyboardSwitcher()
    let folderAccess = FolderAccess()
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
    }

    private func handleRequests() {
        let manager = FileManager.default
        guard
            let files = try? manager.contentsOfDirectory(
                at: FinderRequest.directory,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            )
        else { return }
        for file in files where file.pathExtension == "json" {
            let attributes = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            let data =
                attributes?.isRegularFile == true && (attributes?.fileSize ?? 0) <= 16_384
                ? try? Data(contentsOf: file) : nil
            guard (try? manager.removeItem(at: file)) != nil else { continue }
            guard let data, let request = try? JSONDecoder().decode(FinderRequest.self, from: data)
            else { continue }
            handle(request)
        }
    }

    private func handle(_ request: FinderRequest) {
        let preferences = Preferences.load()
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

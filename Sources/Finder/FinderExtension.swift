import AppKit
import FinderSync
import OSLog

final class FinderExtension: FIFinderSync {
    let controller = FIFinderSyncController.default()
    private let logger = Logger(subsystem: "local.macbeyond.app.finder", category: "Create")
    var submenuTags: [String] = []
    private var presetIDsByTag: [String] = []

    override init() {
        super.init()
        updateDirectories()
        let center = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            center.addObserver(
                self, selector: #selector(updateDirectories), name: event, object: nil)
        }
    }

    @objc private func updateDirectories() {
        let volumes =
            FileManager.default.mountedVolumeURLs(
                includingResourceValuesForKeys: [.volumeIsLocalKey], options: [.skipHiddenVolumes])
            ?? []
        var roots: Set<URL> = [URL(fileURLWithPath: "/", isDirectory: true)]
        for volume in volumes where volume.path.hasPrefix("/Volumes/") {
            guard (try? volume.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true
            else { continue }
            // Use the filesystem path without the directory URL's trailing slash.
            roots.insert(URL(fileURLWithPath: volume.path, isDirectory: false))
        }
        controller.directoryURLs = roots
    }

    override var toolbarItemName: String { "MacBeyond" }
    override var toolbarItemToolTip: String {
        (Preferences.load().language ?? .system).text("MacBeyond folder actions")
    }
    override var toolbarItemImage: NSImage {
        NSImage(named: "MacBeyondGlyph") ?? NSImage()
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        let container = menuKind == .contextualMenuForContainer || menuKind == .toolbarItemMenu
        let item = menuKind == .contextualMenuForItems
        guard container || item, let target = menuTargets(isItem: item).first else { return nil }
        let preferences = Preferences.load()
        let language = preferences.language ?? .system
        let menu = NSMenu()
        let revision = NSPasteboard.general.changeCount
        let clipboard = container ? FinderClipboardItem.readAll(ifUnchanged: revision).first : nil
        let multiple = item && (controller.selectedItemURLs()?.count ?? 0) > 1
        let values =
            item ? try? target.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey]) : nil

        for action in preferences.menuActions where preferences.shows(action) {
            switch action {
            case .openWith, .hashes, .pathAs, .tools:
                addSubmenu(action, to: menu, isItem: item, preferences: preferences)
            case .create:
                addCreation(
                    to: menu, preferences: preferences, language: language, container: container)
            case .terminal:
                if !multiple {
                    let selector =
                        item
                        ? #selector(openItemInTerminal(_:)) : #selector(openContainerInTerminal(_:))
                    add(action, selector: selector, to: menu, language: language)
                }
            case .copyPath:
                let selector = item ? #selector(copyItemPath(_:)) : #selector(copyContainerPath(_:))
                add(action, selector: selector, to: menu, language: language)
            default:
                if multiple && action == .copySHA256 { continue }
                let command = itemCommand(
                    for: action, item: item, values: values, clipboard: clipboard)
                if let command {
                    addItemCommand(command, to: menu, language: language, revision: revision)
                }
            }
        }
        return formattedMenu(menu, toolbar: menuKind == .toolbarItemMenu)
    }

    private func formattedMenu(_ menu: NSMenu, toolbar: Bool) -> NSMenu? {
        guard !menu.items.isEmpty else { return nil }
        if !toolbar {
            menu.insertItem(.separator(), at: 0)
            menu.addItem(.separator())
        }
        return menu
    }

    private func addCreation(
        to menu: NSMenu, preferences: Preferences, language: AppLanguage, container: Bool
    ) {
        guard container else { return }
        if let creation = createMenuItem(preferences: preferences, language: language) {
            menu.addItem(creation)
        }
    }

    private func itemCommand(
        for action: FinderMenuAction, item: Bool, values: URLResourceValues?,
        clipboard: FinderClipboardItem?
    ) -> FinderItemCommand? {
        if action == .invertSelection { return .invertSelection }
        if !item {
            guard let clipboard, clipboard.kind.menuAction == action, clipboard.canOfferPaste
            else { return nil }
            return clipboard.kind == .cut ? .paste : .pasteSymbolicLink
        }
        if action == .copySHA256 && values?.isRegularFile != true { return nil }
        return FinderItemCommand.forSelection(action)
    }

    private func addItemCommand(
        _ command: FinderItemCommand, to menu: NSMenu, language: AppLanguage, revision: Int
    ) {
        let item = NSMenuItem(
            title: language.text(command.title), action: #selector(runItemCommand(_:)),
            keyEquivalent: "")
        item.tag = command.rawValue
        item.target = self
        let isPaste = command == .paste || command == .pasteSymbolicLink
        if isPaste {
            item.tag = revision
            item.action = command == .paste ? #selector(pasteCut(_:)) : #selector(pasteLink(_:))
        }
        let icon = isPaste ? "clipboard" : command.menuAction.icon
        item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        menu.addItem(item)
    }

    @objc private func pasteCut(_ sender: NSMenuItem) {
        run(.paste, revision: sender.tag)
    }

    @objc private func pasteLink(_ sender: NSMenuItem) {
        run(.pasteSymbolicLink, revision: sender.tag)
    }

    @objc private func runItemCommand(_ sender: NSMenuItem) {
        guard let command = FinderItemCommand(rawValue: sender.tag) else { return }
        run(command, revision: nil)
    }

    private func run(_ command: FinderItemCommand, revision: Int?) {
        let isItem = revision == nil && command != .invertSelection
        let targets = menuTargets(isItem: isItem)
        guard let target = targets.first else { return }
        submit(
            FinderRequest(
                itemCommand: command, additionalItems: Array(targets.dropFirst()),
                clipboardRevision: revision, folder: target),
            errorTitle: "Could Not Perform Finder Action")
    }

    private func add(
        _ action: FinderMenuAction, selector: Selector, to menu: NSMenu, language: AppLanguage
    ) {
        let item = NSMenuItem(
            title: language.text(action.title), action: selector, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: action.icon, accessibilityDescription: nil)
        item.target = self
        menu.addItem(item)
    }

    private func createMenuItem(preferences: Preferences, language: AppLanguage) -> NSMenuItem? {
        let submenu = NSMenu()
        for preset in preferences.presets where preset.enabled {
            let item = NSMenuItem(
                title: preset.menuTitle(in: language), action: #selector(create(_:)),
                keyEquivalent: "")
            item.image = preset.icon.image
            item.target = self
            // Finder copies menu items across processes. The tag identifies the original preset.
            item.tag = tag(for: preset.id)
            submenu.addItem(item)
        }
        guard !submenu.items.isEmpty else { return nil }
        let item = NSMenuItem(title: language.text("Create"), action: nil, keyEquivalent: "")
        item.image = PresetIcon.create.image
        item.submenu = submenu
        return item
    }

    func menuTargets(isItem: Bool) -> [URL] {
        let urls =
            isItem
            ? controller.selectedItemURLs() ?? [] : [controller.targetedURL()].compactMap { $0 }
        guard urls.allSatisfy(\.isFileURL) else { return [] }
        return urls.map(\.standardizedFileURL)
    }

    @objc private func openItemInTerminal(_ sender: NSMenuItem) {
        openInTerminal(isItem: true)
    }

    @objc private func openContainerInTerminal(_ sender: NSMenuItem) {
        openInTerminal(isItem: false)
    }

    private func openInTerminal(isItem: Bool) {
        guard let target = menuTargets(isItem: isItem).first else { return }
        let terminal = Preferences.load().terminal ?? .warp
        submit(
            FinderRequest(terminal: terminal, folder: target), errorTitle: "Could Not Open Terminal"
        )
    }

    @objc private func copyItemPath(_ sender: NSMenuItem) {
        copyPath(isItem: true)
    }

    @objc private func copyContainerPath(_ sender: NSMenuItem) {
        copyPath(isItem: false)
    }

    private func copyPath(isItem: Bool) {
        let targets = menuTargets(isItem: isItem)
        guard let target = targets.first else { return }
        submit(
            FinderRequest(
                copyPath: true, additionalItems: Array(targets.dropFirst()), folder: target),
            errorTitle: "Could Not Copy Path")
    }

    private func tag(for presetID: String) -> Int {
        if let index = presetIDsByTag.firstIndex(of: presetID) {
            return index + 1
        }
        presetIDsByTag.append(presetID)
        return presetIDsByTag.count
    }

    @objc private func create(_ sender: NSMenuItem) {
        guard sender.tag > 0, sender.tag <= presetIDsByTag.count,
            let folder = controller.targetedURL()?.standardizedFileURL, folder.isFileURL
        else {
            ErrorLog.record("Invalid preset or target", CocoaError(.fileWriteInvalidFileName))
            logger.error("Finder did not provide a valid preset tag and target folder")
            return
        }
        let request = FinderRequest(presetID: presetIDsByTag[sender.tag - 1], folder: folder)
        submit(request, errorTitle: "Could not create the item")
    }

    func submit(_ request: FinderRequest, errorTitle: String) {
        do {
            let location = try request.enqueue()
            let app = Bundle.main.bundleURL.deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
            // The running app already watches the request directory. Avoid a user reopen event.
            let running = NSRunningApplication.runningApplications(
                withBundleIdentifier: "local.macbeyond.app")
            if running.contains(where: { $0.bundleURL?.path == app.path && !$0.isTerminated }) {
                return
            }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            let workspace = NSWorkspace.shared
            workspace.openApplication(at: app, configuration: config) { [logger] _, error in
                if let error {
                    ErrorLog.record("Launch MacBeyond", error)
                    try? FileManager.default.removeItem(at: location)
                    logger.error(
                        "Could not open MacBeyond: \(error.localizedDescription, privacy: .private)"
                    )
                }
            }
        } catch {
            ErrorLog.record(errorTitle, error)
            let alert = NSAlert(error: error)
            alert.messageText = (Preferences.load().language ?? .system).text(
                errorTitle)
            alert.runModal()
        }
    }
}

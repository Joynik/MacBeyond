import AppKit
import FinderSync
import OSLog

final class FinderExtension: FIFinderSync {
    private let controller = FIFinderSyncController.default()
    private let logger = Logger(subsystem: "local.macbeyond.app.finder", category: "Create")
    private var presetIDsByTag: [String] = []

    override init() {
        super.init()
        updateDirectories()
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(
            self, selector: #selector(updateDirectories), name: NSWorkspace.didMountNotification,
            object: nil)
        center.addObserver(
            self, selector: #selector(updateDirectories), name: NSWorkspace.didUnmountNotification,
            object: nil)
    }

    @objc private func updateDirectories() {
        let volumes =
            FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [
                .volumeIsLocalKey
            ]) ?? []
        let local = volumes.filter {
            (try? $0.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true
        }
        controller.directoryURLs = Set(local + [URL(fileURLWithPath: "/", isDirectory: true)])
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
        guard container || item, let target = menuTarget(isItem: item) else { return nil }
        let preferences = Preferences.load()
        let language = preferences.language ?? .system
        let menu = NSMenu()
        let clipboard = container ? FinderClipboardItem.read() : nil
        let supported = Self.supports(target)
        let values =
            item ? try? target.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey]) : nil

        for action in preferences.menuActions where preferences.shows(action) {
            switch action {
            case .create:
                if container && supported {
                    addCreation(to: menu, preferences: preferences, language: language)
                }
            case .terminal:
                if supported {
                    let selector =
                        item
                        ? #selector(openItemInTerminal(_:)) : #selector(openContainerInTerminal(_:))
                    add(action, selector: selector, to: menu, language: language)
                }
            case .copyPath:
                let selector = item ? #selector(copyItemPath(_:)) : #selector(copyContainerPath(_:))
                add(action, selector: selector, to: menu, language: language)
            default:
                guard supported else { continue }
                let command = itemCommand(
                    for: action, item: item, values: values, clipboard: clipboard)
                if let command { addItemCommand(command, to: menu, language: language) }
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

    private func addCreation(to menu: NSMenu, preferences: Preferences, language: AppLanguage) {
        if let creation = createMenuItem(preferences: preferences, language: language) {
            menu.addItem(creation)
        }
    }

    private func itemCommand(
        for action: FinderMenuAction, item: Bool, values: URLResourceValues?,
        clipboard: FinderClipboardItem?
    ) -> FinderItemCommand? {
        if !item {
            guard let clipboard, clipboard.kind.menuAction == action, clipboard.canOfferPaste
            else { return nil }
            return clipboard.kind == .cut ? .paste : .pasteSymbolicLink
        }
        switch action {
        case .copyName: return .copyName
        case .copyFullName: return values?.isDirectory == false ? .copyFullName : nil
        case .cut: return .cut
        case .moveTo: return .moveTo
        case .copyTo: return .copyTo
        case .copySHA256: return values?.isRegularFile == true ? .copySHA256 : nil
        case .symbolicLink: return .copySymbolicLink
        default: return nil
        }
    }

    private func addItemCommand(
        _ command: FinderItemCommand, to menu: NSMenu, language: AppLanguage
    ) {
        let item = NSMenuItem(
            title: language.text(command.title), action: #selector(runItemCommand(_:)),
            keyEquivalent: "")
        item.tag = command.rawValue
        item.target = self
        let isPaste = command == .paste || command == .pasteSymbolicLink
        let icon = isPaste ? "clipboard" : command.menuAction.icon
        item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        menu.addItem(item)
    }

    @objc private func runItemCommand(_ sender: NSMenuItem) {
        guard let command = FinderItemCommand(rawValue: sender.tag) else { return }
        let isItem = command != .paste && command != .pasteSymbolicLink
        guard let target = menuTarget(isItem: isItem), Self.supports(target) else { return }
        submit(
            FinderRequest(itemCommand: command, folder: target),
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

    private func menuTarget(isItem: Bool) -> URL? {
        let target: URL?
        if isItem {
            guard let selected = controller.selectedItemURLs(), selected.count == 1 else {
                return nil
            }
            target = selected.first
        } else {
            target = controller.targetedURL()
        }
        guard let target = target?.standardizedFileURL, target.isFileURL else { return nil }
        return target
    }

    @objc private func openItemInTerminal(_ sender: NSMenuItem) {
        openInTerminal(isItem: true)
    }

    @objc private func openContainerInTerminal(_ sender: NSMenuItem) {
        openInTerminal(isItem: false)
    }

    private func openInTerminal(isItem: Bool) {
        guard let target = menuTarget(isItem: isItem), Self.supports(target) else { return }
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
        guard let target = menuTarget(isItem: isItem) else { return }
        submit(FinderRequest(copyPath: true, folder: target), errorTitle: "Could Not Copy Path")
    }

    private static func supports(_ folder: URL) -> Bool {
        guard folder.isFileURL else { return false }
        let path = folder.path
        return !["/Library/CloudStorage", "/Library/Mobile Documents"].contains { marker in
            path.hasSuffix(marker) || path.contains(marker + "/")
        }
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
            let folder = controller.targetedURL()?.standardizedFileURL, Self.supports(folder)
        else {
            logger.error("Finder did not provide a valid preset tag and target folder")
            return
        }
        let request = FinderRequest(presetID: presetIDsByTag[sender.tag - 1], folder: folder)
        submit(request, errorTitle: "Could not create the item")
    }

    private func submit(_ request: FinderRequest, errorTitle: String) {
        do {
            let location = try request.enqueue()
            let app = Bundle.main.bundleURL.deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            let workspace = NSWorkspace.shared
            workspace.openApplication(at: app, configuration: config) { [logger] _, error in
                if let error {
                    try? FileManager.default.removeItem(at: location)
                    logger.error(
                        "Could not open MacBeyond: \(error.localizedDescription, privacy: .private)"
                    )
                }
            }
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = (Preferences.load().language ?? .system).text(
                errorTitle)
            alert.runModal()
        }
    }
}

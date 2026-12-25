import AppKit
import Carbon.HIToolbox
import UniformTypeIdentifiers

@MainActor
final class TypingActions {
    static let renameMarker: Int64 = 0x4D42_524E
    private var typing = TypingOptions()
    private var finder = FinderOptions()
    private var favorites = [ShortcutKey: URL]()
    private var lastLayout: [String: String] = [:]
    private var currentApp: String?
    private var activation: Task<Void, Never>?
    private var pendingRestore: (() -> Void)?

    init() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(activated),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        let name = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(layoutChanged), name: name, object: nil)
        currentApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    func configure(_ preferences: Preferences) {
        typing = preferences.typingOptions
        finder = preferences.finderOptions
        favorites.removeAll(keepingCapacity: true)
        for folder in finder.activeFavorites {
            guard let shortcut = folder.shortcut else { continue }
            let key = ShortcutKey(shortcut)
            if favorites[key] == nil { favorites[key] = folder.url }
        }
        activation?.cancel()
    }

    @objc private func layoutChanged(_ note: Notification) {
        guard typing.rulesEnabled, let app = currentApp,
            app == NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            typing.rules.contains(where: { $0.id == app && $0.layout.isEmpty }),
            let layout = KeyboardSource.currentID
        else { return }
        lastLayout[app] = layout
    }

    @objc private func activated(_ note: Notification) {
        activation?.cancel()
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        currentApp = app?.bundleIdentifier
        guard typing.rulesEnabled, let id = currentApp,
            let rule = typing.rules.first(where: { $0.id == id })
        else { return }
        guard let target = rule.layout.isEmpty ? lastLayout[id] : rule.layout else {
            lastLayout[id] = KeyboardSource.currentID
            return
        }
        activation = Task {
            await Task.yield()
            guard !Task.isCancelled,
                NSWorkspace.shared.frontmostApplication?.bundleIdentifier == id,
                KeyboardSource.currentID != target,
                let source = KeyboardSource.enabled().first(where: { $0.id == target })
            else { return }
            let result = TISSelectInputSource(source.source)
            if result != noErr {
                ErrorLog.record(
                    "Select app layout", NSError(domain: NSOSStatusErrorDomain, code: Int(result)))
            }
        }
    }

    func handle(_ event: CGEvent, inFileView: (pid_t) -> Bool) -> Bool {
        let key = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let mask: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand]
        let flags = Int(event.flags.intersection(mask).rawValue)
        if let folder = favorites[ShortcutKey(code: key, flags: flags)] {
            if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                Task { NSWorkspace.shared.open(folder) }
            }
            return true
        }
        let rename = finder.rename?.matches(keyCode: key, modifiers: flags) == true
        let open = finder.openOnReturn && key == kVK_Return && flags == 0
        let paste = typing.pasteEnabled && (key == kVK_ANSI_V || key == typing.pasteKey.keyCode)
        guard rename || open || paste,
            let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier,
            id != Bundle.main.bundleIdentifier
        else { return false }
        if id == "com.apple.finder", inFileView(app.processIdentifier) {
            if rename || open {
                event.setIntegerValueField(
                    .keyboardEventKeycode, value: Int64(rename ? kVK_Return : kVK_ANSI_O))
                event.flags = rename ? [] : .maskCommand
            }
            return false
        }
        guard let plain = typing.plainPaste(key: key, flags: flags, app: id) else { return false }
        return pasteText(event, plain: plain, pid: app.processIdentifier)
    }

    private func pasteText(_ event: CGEvent, plain: Bool, pid: pid_t) -> Bool {
        let board = NSPasteboard.general
        guard Self.accepts(board) else { return false }
        if plain, board.pasteboardItems?.first?.types != [.string] {
            // Materialize rich representations only after the event tap has returned.
            let revision = board.changeCount
            DispatchQueue.main.async { [weak self] in
                guard let self, board.changeCount == revision,
                    NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
                else { return }
                guard self.prepare(board) else { return }
                for down in [true, false] {
                    let paste = CGEvent(
                        keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
                    paste?.flags = .maskCommand
                    paste?.setIntegerValueField(.eventSourceUserData, value: Self.renameMarker)
                    paste?.postToPid(pid)
                }
            }
            return true
        }
        if !plain {
            pendingRestore?()
            pendingRestore = nil
        }
        event.setIntegerValueField(.keyboardEventKeycode, value: Int64(kVK_ANSI_V))
        event.flags = .maskCommand
        return false
    }

    static func accepts(_ board: NSPasteboard) -> Bool {
        guard let items = board.pasteboardItems, items.count == 1, let item = items.first,
            item.types.contains(.string), !item.types.contains(.fileURL),
            !item.types.contains(.png), !item.types.contains(.tiff),
            !item.types.contains(NSPasteboard.PasteboardType("local.macbeyond.finder-transfer"))
        else { return false }
        return !item.types.contains {
            $0.rawValue.hasPrefix("org.nspasteboard.")
                || UTType($0.rawValue)?.conforms(to: .image) == true
        }
    }

    func prepare(_ board: NSPasteboard) -> Bool {
        let revision = board.changeCount
        guard let item = board.pasteboardItems?.first, let text = item.string(forType: .string)
        else { return false }
        if item.types == [.string] { return true }
        let original = NSPasteboardItem()
        for type in item.types {
            guard let data = item.data(forType: type), original.setData(data, forType: type) else {
                return false
            }
        }
        guard board.changeCount == revision else { return false }
        board.clearContents()
        guard board.setString(text, forType: .string) else {
            board.writeObjects([original])
            return false
        }
        let expected = board.changeCount
        let restore = {
            guard board.changeCount == expected else { return }
            board.clearContents()
            board.writeObjects([original])
        }
        pendingRestore = restore
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            if board.changeCount == expected { restore() }
            if self?.revision == expected { self?.pendingRestore = nil }
        }
        self.revision = expected
        return true
    }

    private var revision: Int?
}

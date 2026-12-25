import AppKit

@MainActor
final class FinderItemActions {
    let board: NSPasteboard
    let operations = FileOperations()

    private let chooseDestination: (([URL], Bool) async throws -> URL?)?
    private let renameLink: ((String) -> String?)?

    init(
        board: NSPasteboard = .general,
        chooseDestination: (([URL], Bool) async throws -> URL?)? = nil,
        renameLink: ((String) -> String?)? = nil
    ) {
        self.board = board
        self.chooseDestination = chooseDestination
        self.renameLink = renameLink
    }

    private weak var destinationPanel: NSOpenPanel?
    let cutShortcut = FinderCutPasteShortcut()

    func perform(_ command: FinderItemCommand, urls: [URL], revision: Int? = nil) async throws {
        guard let url = urls.first else { return }
        switch command {
        case .invertSelection:
            try FinderHotkeySelection.invert(in: url)
        case .copyName, .copyFullName:
            let initial = revision ?? board.changeCount
            let names = try await Task.detached(priority: .userInitiated) {
                try FinderFileTransfer.names(urls, full: command == .copyFullName)
            }.value
            try FinderClipboardItem.copyText(names, ifUnchanged: initial, to: board)
        case .cut, .copySymbolicLink:
            let kind: FinderClipboardKind = command == .cut ? .cut : .symbolicLink
            let initial = revision ?? board.changeCount
            guard initial == board.changeCount else { return }
            let sources = try await Task.detached(priority: .userInitiated) {
                try urls.map { source in
                    _ = try FinderFileTransfer.localDirectory(source.deletingLastPathComponent())
                    return try FinderClipboardItem(kind, source: source)
                }
            }.value
            try FinderClipboardItem.write(sources, ifUnchanged: initial, to: board)
        case .moveTo, .copyTo:
            try await transfer(urls, move: command == .moveTo)
        case .copySHA256:
            try await copy(.sha256, urls: urls, revision: revision ?? board.changeCount)
        case .paste, .pasteSymbolicLink:
            guard let revision else { throw CocoaError(.fileReadUnknown) }
            try await paste(command == .paste ? .cut : .symbolicLink, in: url, revision: revision)
        }
    }

    private func transfer(_ sources: [URL], move: Bool) async throws {
        let items = try await Task.detached(priority: .userInitiated) {
            try sources.map { try FinderClipboardItem(.cut, source: $0) }
        }.value
        let destination = try await (chooseDestination ?? pickDestination)(sources, move)
        guard let destination else { return }
        _ = try await transfer(items, to: destination, move: move)
    }

    private func transfer(
        _ items: [FinderClipboardItem], to destination: URL, move: Bool
    ) async throws -> Int {
        try await operations.run(move ? "Move Item" : "Copy Item", total: items.count) { counter in
            try FinderFileTransfer.transfer(items, to: destination, move: move, counter: &counter)
            return counter.completed
        }
    }

    private func pickDestination(_ sources: [URL], _ move: Bool) async throws -> URL? {
        let name = move ? "Move to…" : "Copy to…"
        let preferences = PreferencesStore.shared.current
        let language = preferences.language ?? .system
        let picker = NSOpenPanel()
        destinationPanel = picker
        picker.title = language.text(name)
        picker.prompt = language.text(move ? "Move Item" : "Copy Item")
        picker.directoryURL = sources.first?.deletingLastPathComponent()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        let favorites = preferences.finderOptions.activeFavorites
        if !favorites.isEmpty {
            let button = NSPopUpButton(
                frame: NSRect(x: 0, y: 0, width: 300, height: 28), pullsDown: true)
            button.addItem(withTitle: language.text("Favorite Folders"))
            for folder in favorites {
                let item = NSMenuItem(
                    title: folder.id, action: #selector(selectFavorite(_:)), keyEquivalent: "")
                item.representedObject = folder.url
                item.target = self
                button.menu?.addItem(item)
            }
            picker.accessoryView = button
        }
        NSApp.activate()
        return await picker.begin() == .OK ? picker.url : nil
    }

    @objc private func selectFavorite(_ item: NSMenuItem) {
        if let panel = destinationPanel, let url = item.representedObject as? URL {
            panel.directoryURL = url
        }
    }

    private func paste(_ kind: FinderClipboardKind, in folder: URL, revision: Int) async throws {
        let items = FinderClipboardItem.readAll(from: board, ifUnchanged: revision)
        guard items.first?.kind == kind else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        if kind == .cut {
            let moved = try await transfer(items, to: folder, move: true)
            guard moved > 0, board.changeCount == revision else { return }
            if moved == items.count {
                board.clearContents()
            } else {
                try FinderClipboardItem.write(
                    Array(items.dropFirst(moved)), ifUnchanged: revision, to: board)
            }
        } else {
            guard items.allSatisfy(\.sourceMatches) else { throw CocoaError(.fileReadNoSuchFile) }
            for item in items { guard try pasteLink(item, in: folder) else { break } }
        }
    }

    private func pasteLink(_ item: FinderClipboardItem, in folder: URL) throws -> Bool {
        let source = item.source
        var name = source.lastPathComponent
        while true {
            do {
                guard item.sourceMatches else { throw CocoaError(.fileReadNoSuchFile) }
                try FinderFileTransfer.createLink(to: source, in: folder, name: name)
                return true
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                guard let replacement = (renameLink ?? replacementName)(name) else { return false }
                name = replacement
            }
        }
    }

    private func replacementName(for name: String) -> String? {
        let language = PreferencesStore.shared.current.language ?? .system
        let alert = NSAlert()
        alert.messageText = language.text("Choose a Name for the Symbolic Link")
        alert.informativeText = language.text("An item with that name already exists.")
        alert.addButton(withTitle: language.text("Create"))
        alert.addButton(withTitle: language.text("Cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = name
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }
}

extension FinderItemActions {
    // Native Paste and Move preserves Finder's collision and cross-volume dialogs.
    func pasteInFinder(revision: Int) async throws {
        let items = FinderClipboardItem.readAll(from: board, ifUnchanged: revision)
        guard items.first?.kind == .cut else { return }
        let valid = await Task.detached(priority: .userInitiated) {
            items.allSatisfy(\.sourceMatches)
        }.value
        guard board.changeCount == revision,
            let app = NSWorkspace.shared.frontmostApplication,
            app.bundleIdentifier == "com.apple.finder",
            cutShortcut.finderFileViewIsFocused(pid: app.processIdentifier)
        else { return }
        guard valid else { throw CocoaError(.fileReadNoSuchFile) }
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: down)
            event?.flags = [.maskCommand, .maskAlternate]
            event?.setIntegerValueField(.eventSourceUserData, value: TypingActions.renameMarker)
            event?.postToPid(app.processIdentifier)
        }
    }
}

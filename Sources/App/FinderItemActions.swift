import AppKit

@MainActor
final class FinderItemActions {
    let board: NSPasteboard

    init(board: NSPasteboard = .general) { self.board = board }

    private weak var destinationPanel: NSOpenPanel?
    let cutShortcut = FinderCutPasteShortcut()

    func refreshShortcut() { cutShortcut.start() }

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
            let sources = try urls.map { source in
                _ = try FinderFileTransfer.localDirectory(source.deletingLastPathComponent())
                return try FinderClipboardItem(kind, source: source)
            }
            try FinderClipboardItem.write(sources, to: board)
            refreshShortcut()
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
        guard await picker.begin() == .OK, let destination = picker.url else { return }
        try await Task.detached(priority: .userInitiated) {
            try FinderFileTransfer.transfer(sources, to: destination, move: move)
        }.value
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
            try await Task.detached(priority: .userInitiated) {
                try FinderFileTransfer.transfer(items, to: folder, move: true)
            }.value
            if board.changeCount == revision { board.clearContents() }
        } else {
            guard items.allSatisfy(\.sourceMatches) else { throw CocoaError(.fileReadNoSuchFile) }
            for item in items { try pasteLink(item.source, in: folder) }
        }
    }

    private func pasteLink(_ source: URL, in folder: URL) throws {
        var name = source.lastPathComponent
        while true {
            do {
                try FinderFileTransfer.createLink(to: source, in: folder, name: name)
                return
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                guard let replacement = replacementName(for: name) else { return }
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

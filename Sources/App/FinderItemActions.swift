import AppKit

@MainActor
final class FinderItemActions {
    let cutShortcut = FinderCutPasteShortcut()

    func refreshShortcut() { cutShortcut.start() }

    func perform(_ command: FinderItemCommand, url: URL) async throws {
        switch command {
        case .copyName:
            let folder = try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory
            try copyText(
                folder == true
                    ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent)
        case .copyFullName:
            try copyText(url.lastPathComponent)
        case .cut:
            try prepare(.cut, source: url)
            refreshShortcut()
        case .copySymbolicLink:
            try prepare(.symbolicLink, source: url)
        case .moveTo, .copyTo:
            try await transfer(url, move: command == .moveTo)
        case .copySHA256:
            let result = try await Task.detached(priority: .userInitiated) {
                try FinderFileTransfer.sha256(url)
            }.value
            try copyText(result)
        case .paste, .pasteSymbolicLink:
            try await paste(command == .paste ? .cut : .symbolicLink, in: url)
        }
    }

    private func prepare(_ kind: FinderClipboardKind, source: URL) throws {
        _ = try FinderFileTransfer.localDirectory(source.deletingLastPathComponent())
        try FinderClipboardItem(kind, source: source).write()
    }

    private func copyText(_ value: String) throws {
        let clipboard = NSPasteboard.general
        clipboard.clearContents()
        guard clipboard.setString(value, forType: .string) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private func transfer(_ source: URL, move: Bool) async throws {
        let name = move ? "Move to…" : "Copy to…"
        let language = Preferences.load().language ?? .system
        let picker = NSOpenPanel()
        picker.title = language.text(name)
        picker.prompt = language.text(move ? "Move Item" : "Copy Item")
        picker.directoryURL = source.deletingLastPathComponent()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        NSApp.activate()
        guard await picker.begin() == .OK, let destination = picker.url else { return }
        try await Task.detached(priority: .userInitiated) {
            try FinderFileTransfer.transfer(source, to: destination, move: move)
        }.value
    }

    private func paste(_ kind: FinderClipboardKind, in folder: URL) async throws {
        let board = NSPasteboard.general
        let changeCount = board.changeCount
        guard let item = FinderClipboardItem.read(), item.kind == kind, item.sourceMatches else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        if kind == .cut {
            try await Task.detached(priority: .userInitiated) {
                guard item.sourceMatches else { throw CocoaError(.fileReadNoSuchFile) }
                try FinderFileTransfer.transfer(item.source, to: folder, move: true)
            }.value
            if board.changeCount == changeCount { board.clearContents() }
        } else {
            try pasteLink(item.source, in: folder)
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
        let language = Preferences.load().language ?? .system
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

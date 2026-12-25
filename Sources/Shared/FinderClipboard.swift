import AppKit

enum FinderClipboardKind: String, Codable {
    case cut, symbolicLink

    var menuAction: FinderMenuAction { self == .cut ? .cut : .symbolicLink }
}

struct FinderClipboardItem: Codable {
    private static let type = NSPasteboard.PasteboardType("local.macbeyond.finder-transfer")

    let kind: FinderClipboardKind
    let source: URL
    private let device: Int32
    private let inode: UInt64

    init(_ kind: FinderClipboardKind, source: URL) throws {
        var info = stat()
        guard source.isFileURL, lstat(source.path, &info) == 0 else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        self.kind = kind
        self.source = source
        device = info.st_dev
        inode = info.st_ino
    }

    var byteCount: Int64 {
        var info = stat()
        guard lstat(source.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return 0 }
        return info.st_size
    }

    var sourceMatches: Bool { matchesSource(allowInaccessible: false) }

    // Finder Sync may lack access to the source directory. The host validates again on paste.
    var canOfferPaste: Bool { matchesSource(allowInaccessible: true) }

    private func matchesSource(allowInaccessible: Bool) -> Bool {
        matches(source, allowInaccessible: allowInaccessible)
    }

    func matches(_ source: URL, allowInaccessible: Bool = false) -> Bool {
        guard source.isFileURL else { return false }
        var info = stat()
        guard lstat(source.path, &info) == 0 else {
            return allowInaccessible && (errno == EACCES || errno == EPERM)
        }
        return info.st_dev == device && info.st_ino == inode
    }

    static func copyText(
        _ value: String, ifUnchanged revision: Int? = nil, to board: NSPasteboard = .general
    ) throws {
        if let revision, board.changeCount != revision { return }
        board.clearContents()
        guard board.setString(value, forType: .string) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    func write(to board: NSPasteboard = .general) throws {
        try Self.write([self], to: board)
    }

    static func write(
        _ sources: [Self], ifUnchanged revision: Int? = nil, to board: NSPasteboard = .general
    ) throws {
        let items = try sources.map { source in
            let item = NSPasteboardItem()
            let payload = try JSONEncoder().encode(source)
            guard item.setData(payload, forType: type) else { throw CocoaError(.fileWriteUnknown) }
            if source.kind == .cut {
                guard item.setString(source.source.absoluteString, forType: .fileURL) else {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
            return item
        }
        if let revision, board.changeCount != revision { return }
        board.clearContents()
        guard board.writeObjects(items) else { throw CocoaError(.fileWriteUnknown) }
    }

    static func offersCut(_ board: NSPasteboard) -> Bool {
        guard let types = board.types else { return false }
        return types.contains(type) && types.contains(.fileURL)
    }

    static func read(from board: NSPasteboard = .general) -> Self? {
        readAll(from: board).first
    }

    static func readAll(
        from board: NSPasteboard = .general,
        ifUnchanged revision: Int? = nil
    ) -> [Self] {
        let initial = board.changeCount
        if let revision, revision != initial { return [] }
        guard board.types?.contains(type) == true, let items = board.pasteboardItems else {
            return []
        }
        var result: [Self] = []
        for item in items {
            guard let data = item.data(forType: type), data.count <= 16_384,
                let transfer = try? JSONDecoder().decode(Self.self, from: data),
                result.isEmpty || result.first?.kind == transfer.kind
            else { return [] }
            let url = item.string(forType: .fileURL)
            if transfer.kind == .cut, url != transfer.source.absoluteString {
                return []
            }
            result.append(transfer)
        }
        return board.changeCount == initial ? result : []
    }
}

enum FinderItemCommand: Int, Codable, CaseIterable {
    case copyName = 100
    case copyFullName, cut, moveTo, copyTo, copySHA256, copySymbolicLink, paste, pasteSymbolicLink,
        invertSelection

    var menuAction: FinderMenuAction {
        switch self {
        case .invertSelection: .invertSelection
        case .copyName: .copyName
        case .copyFullName: .copyFullName
        case .cut, .paste: .cut
        case .moveTo: .moveTo
        case .copyTo: .copyTo
        case .copySHA256: .copySHA256
        case .copySymbolicLink, .pasteSymbolicLink: .symbolicLink
        }
    }

    static func forSelection(_ action: FinderMenuAction) -> Self? {
        allCases.first { $0 != .paste && $0 != .pasteSymbolicLink && $0.menuAction == action }
    }

    var title: String {
        switch self {
        case .paste: "Paste Cut Item"
        case .pasteSymbolicLink: "Paste Symbolic Link"
        default: menuAction.title
        }
    }
}

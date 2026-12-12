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

    var sourceMatches: Bool { matchesSource(allowInaccessible: false) }

    // Finder Sync may lack access to the source directory. The host validates again on paste.
    var canOfferPaste: Bool { matchesSource(allowInaccessible: true) }

    private func matchesSource(allowInaccessible: Bool) -> Bool {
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
        let item = NSPasteboardItem()
        let payload = try JSONEncoder().encode(self)
        guard item.setData(payload, forType: Self.type) else { throw CocoaError(.fileWriteUnknown) }
        if kind == .cut {
            guard item.setString(source.absoluteString, forType: .fileURL) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        board.clearContents()
        guard board.writeObjects([item]) else { throw CocoaError(.fileWriteUnknown) }
    }

    static func read(from board: NSPasteboard = .general) -> Self? {
        guard let data = board.data(forType: type), data.count <= 16_384 else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

enum FinderItemCommand: Int, Codable, CaseIterable {
    case copyName = 100
    case copyFullName, cut, moveTo, copyTo, copySHA256, copySymbolicLink, paste, pasteSymbolicLink

    var menuAction: FinderMenuAction {
        switch self {
        case .copyName: .copyName
        case .copyFullName: .copyFullName
        case .cut, .paste: .cut
        case .moveTo: .moveTo
        case .copyTo: .copyTo
        case .copySHA256: .copySHA256
        case .copySymbolicLink, .pasteSymbolicLink: .symbolicLink
        }
    }

    var title: String {
        switch self {
        case .paste: "Paste Cut Item"
        case .pasteSymbolicLink: "Paste Symbolic Link"
        default: menuAction.title
        }
    }
}

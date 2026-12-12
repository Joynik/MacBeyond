import AppKit
import XCTest

final class FinderFileTransferTests: XCTestCase {
    private func fixture() throws -> (source: URL, destination: URL) {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let destination = folder.appending(path: "Destination")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "Example.txt")
        try Data("abc".utf8).write(to: file)
        return (file, destination)
    }

    func testCopiesAndMovesWithoutReplacingExistingFile() throws {
        let (source, folder) = try fixture()
        let existing = folder.appending(path: source.lastPathComponent)
        try FinderFileTransfer.transfer(source, to: folder, move: false)
        XCTAssertEqual(try Data(contentsOf: existing), Data("abc".utf8))
        try Data("keep".utf8).write(to: existing)
        XCTAssertThrowsError(try FinderFileTransfer.transfer(source, to: folder, move: true))
        XCTAssertEqual(try Data(contentsOf: existing), Data("keep".utf8))
        XCTAssertEqual(try Data(contentsOf: source), Data("abc".utf8))

        try FileManager.default.removeItem(at: existing)
        try FinderFileTransfer.transfer(source, to: folder, move: true)
        XCTAssertEqual(try Data(contentsOf: existing), Data("abc".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    }

    func testSymbolicLinkKeepsExistingObjectAndAcceptsNewName() throws {
        let (source, folder) = try fixture()
        let existing = folder.appending(path: source.lastPathComponent)
        try Data("keep".utf8).write(to: existing)
        XCTAssertThrowsError(
            try FinderFileTransfer.createLink(
                to: source, in: folder, name: source.lastPathComponent)
        ) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileWriteFileExists)
        }
        try FinderFileTransfer.createLink(to: source, in: folder, name: "Reference.txt")
        let link = folder.appending(path: "Reference.txt")
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: link.path), source.path)
        XCTAssertEqual(try Data(contentsOf: existing), Data("keep".utf8))
    }

    func testCopiesExpectedSHA256AndRejectsFolders() throws {
        let (source, folder) = try fixture()
        XCTAssertEqual(
            try FinderFileTransfer.sha256(source),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
        XCTAssertThrowsError(try FinderFileTransfer.sha256(folder))
    }

    func testCutPublishesAFileURLAndNormalCopyClearsItsMarker() throws {
        let (source, _) = try fixture()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try FinderClipboardItem(.cut, source: source).write(to: board)
        let urls = board.readObjects(forClasses: [NSURL.self]) as? [URL]
        XCTAssertEqual(urls, [source])
        XCTAssertEqual(FinderClipboardItem.read(from: board)?.kind, .cut)
        board.clearContents()
        XCTAssertTrue(board.setString("ordinary copy", forType: .string))
        XCTAssertNil(FinderClipboardItem.read(from: board))
    }

    func testCutIdentityExpiresAfterMovingOriginal() throws {
        let (source, folder) = try fixture()
        let item = try FinderClipboardItem(.cut, source: source)
        XCTAssertTrue(item.sourceMatches)
        try FinderFileTransfer.transfer(source, to: folder, move: true)
        try Data("replacement".utf8).write(to: source)
        XCTAssertFalse(item.sourceMatches)
    }
}

extension FinderFileTransferTests {
    func testDelayedChecksumPreservesNewClipboardContents() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let revision = board.changeCount
        try FinderClipboardItem.copyText("newer", to: board)
        try FinderClipboardItem.copyText("checksum", ifUnchanged: revision, to: board)
        XCTAssertEqual(board.string(forType: .string), "newer")
        try FinderClipboardItem.copyText("checksum", ifUnchanged: board.changeCount, to: board)
        XCTAssertEqual(board.string(forType: .string), "checksum")
    }
}

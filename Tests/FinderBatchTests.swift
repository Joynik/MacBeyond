import AppKit
import XCTest

final class FinderBatchTests: XCTestCase {
    func testFinderServicesExcludeCreateAndRequireSingleDestination() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent()
        let data = try Data(contentsOf: root.appending(path: "Config/App.plist"))
        let plist =
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        let entries = try XCTUnwrap(plist?["NSServices"] as? [[String: Any]])
        let keys = entries.compactMap { $0["NSUserData"] as? String }.sorted()
        let formats = FileFormat.allCases.filter { $0 != .full && $0 != .sha256 }.map(\.rawValue)
        XCTAssertEqual(keys, (FinderService.allCases.map(\.rawValue) + formats).sorted())
        XCTAssertTrue(FinderMenuAction.allCases.contains(.create))
        XCTAssertFalse(keys.contains("create"))
        let shared =
            FinderMenuAction.allCases.filter {
                ![.create, .pathAs, .hashes, .openWith, .tools].contains($0)
            }.map(\.rawValue) + formats
        XCTAssertEqual(keys, (shared + ["paste", "pasteSymbolicLink"]).sorted())
        XCTAssertTrue(entries.allSatisfy { $0["NSMessage"] as? String == "performFinderService" })
        let folder = try directory()
        let file = folder.appending(path: "test.txt")
        try Data().write(to: file)
        for service in [FinderService.paste, .pasteSymbolicLink] {
            XCTAssertEqual(
                try service.destination([folder]).path, folder.resolvingSymlinksInPath().path)
            XCTAssertThrowsError(try service.destination([file]))
            XCTAssertThrowsError(try service.destination([folder, folder]))
        }
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func testBatchNamesCutAndRequestPreserveOrder() throws {
        let root = try directory()
        let file = root.appending(path: "one.txt")
        let folder = root.appending(path: "two.dir", directoryHint: .isDirectory)
        try Data().write(to: file)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let urls = [file, folder]
        XCTAssertEqual(try FinderFileTransfer.names(urls, full: false), "one\ntwo.dir")
        XCTAssertEqual(try FinderFileTransfer.names(urls, full: true), "one.txt\ntwo.dir")
        let request = FinderRequest(itemCommand: .copyName, additionalItems: [folder], folder: file)
        let payload = try JSONEncoder().encode(request)
        XCTAssertEqual(try JSONDecoder().decode(FinderRequest.self, from: payload).targets, urls)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try FinderClipboardItem.write(
            urls.map { try FinderClipboardItem(.cut, source: $0) }, to: board)
        XCTAssertEqual(FinderClipboardItem.readAll(from: board).map(\.source), urls)
        XCTAssertEqual(board.readObjects(forClasses: [NSURL.self]) as? [URL], urls)
        XCTAssertFalse(FinderPaste.accepts(board))
    }

    func testBatchPreflightsConflictsBeforeMovingAnyFile() throws {
        let root = try directory()
        let urls = ["a", "b"].map { root.appending(path: $0) }
        for url in urls { try Data([1]).write(to: url) }
        let destination = try directory()
        let existing = destination.appending(path: "b")
        try Data([2]).write(to: existing)
        XCTAssertThrowsError(try FinderFileTransfer.transfer(urls, to: destination, move: true))
        XCTAssertEqual(try Data(contentsOf: urls[0]), Data([1]))
        XCTAssertEqual(try Data(contentsOf: existing), Data([2]))
        try FileManager.default.removeItem(at: existing)
        try FinderFileTransfer.transfer(urls, to: destination, move: true)
        for url in urls {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
            XCTAssertEqual(
                try Data(contentsOf: destination.appending(path: url.lastPathComponent)), Data([1]))
        }
    }

    func testPasteCreatesUniqueUTF8FilesAndPNG() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let folder = try directory()
        try FinderClipboardItem.copyText("Тест\n123", to: board)
        let first = try FinderPaste.save(board, in: folder, language: .english)
        let second = try FinderPaste.save(board, in: folder, language: .english)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(first.pathExtension, "txt")
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "Тест\n123")
        let image = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        board.clearContents()
        board.setData(image.tiffRepresentation, forType: .tiff)
        let png = try FinderPaste.save(board, in: folder, language: .english)
        XCTAssertEqual(png.pathExtension, "png")
        XCTAssertEqual(NSBitmapImageRep(data: try Data(contentsOf: png))?.pixelsWide, 2)
    }
}

extension FinderBatchTests {
    func testMissingSecondSourceLeavesFirstInPlace() throws {
        let root = try directory()
        let first = root.appending(path: "one")
        let target = try directory()
        try Data([42]).write(to: first)
        XCTAssertThrowsError(
            try FinderFileTransfer.transfer(
                [first, root.appending(path: "missing")], to: target, move: true))
        XCTAssertEqual(try Data(contentsOf: first), Data([42]))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [])
    }

    func testQueuedPasteRejectsReplacementCut() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let first = try directory()
        let second = try directory()
        try FinderClipboardItem(.cut, source: first).write(to: board)
        let revision = board.changeCount
        XCTAssertEqual(
            FinderClipboardItem.readAll(from: board, ifUnchanged: revision).first?.source, first)
        try FinderClipboardItem(.cut, source: second).write(to: board)
        XCTAssertTrue(FinderClipboardItem.readAll(from: board, ifUnchanged: revision).isEmpty)
        XCTAssertEqual(FinderClipboardItem.read(from: board)?.source, second)
    }

    func testDuplicateSourceCannotPartiallyMove() throws {
        let first = try directory()
        let target = try directory()
        XCTAssertThrowsError(
            try FinderFileTransfer.transfer([first, first], to: target, move: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
    }

    func testCommandRejectsOversizedOutput() async throws {
        do {
            _ = try await SystemCommand.run(
                "/usr/bin/head", ["-c", "1048577", "/dev/zero"], capture: true)
            XCTFail("Oversized command output was accepted")
        } catch {
            XCTAssertEqual((error as? CocoaError)?.code, .fileReadTooLarge)
        }
    }
}

extension FinderBatchTests {
    func testMoveRollsBackOnLateFailure() throws {
        let root = try directory()
        let target = try directory()
        let files = ["a", "b"].map { root.appending(path: $0) }
        for file in files { try Data([7]).write(to: file) }
        let items = try files.map { try FinderClipboardItem(.cut, source: $0) }
        XCTAssertThrowsError(
            try FinderFileTransfer.transfer(items, to: target, move: true) { src, dst in
                if src == files[1] { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.moveItem(at: src, to: dst)
            })
        for file in files { XCTAssertEqual(try Data(contentsOf: file), Data([7])) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [])
    }

    @MainActor
    func testRecordingBypassesGlobalCommand() throws {
        let shortcut = FinderCutPasteShortcut()
        shortcut.commandHandler = { _ in true }
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 20, keyDown: true))
        let token = try XCTUnwrap(ShortcutRecorder.start { $0 })
        defer { ShortcutRecorder.stop(token) }
        XCTAssertFalse(shortcut.handle(.keyDown, event: event))
        XCTAssertNil(ShortcutRecorder.start { $0 })
        ShortcutRecorder.stop(token)
        XCTAssertTrue(shortcut.handle(.keyDown, event: event))
    }

    @MainActor
    func testHotkeyHashesSelectionInOrder() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let root = try directory()
        let files = ["z", "a"].map { root.appending(path: $0) }
        try Data("abc".utf8).write(to: files[0])
        try Data().write(to: files[1])
        try await FinderItemActions(board: board).perform(.copySHA256, urls: files)
        let first = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        let second = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        XCTAssertEqual(board.string(forType: .string), first + "\n" + second)
    }
}

extension FinderBatchTests {
    @MainActor
    func testPasteRequiresOriginalRevisionAndPreservesReplacement() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let actions = FinderItemActions(board: board)
        let root = try directory()
        let target = try directory()
        let file = root.appending(path: "test")
        try Data([9]).write(to: file)
        let item = try FinderClipboardItem(.cut, source: file)
        try item.write(to: board)
        let request = FinderRequest(
            itemCommand: .paste, clipboardRevision: board.changeCount, folder: target)
        let received = try JSONDecoder().decode(
            FinderRequest.self, from: JSONEncoder().encode(request))
        XCTAssertEqual(received.clipboardRevision, board.changeCount)
        try item.write(to: board)
        for revision in [nil, received.clipboardRevision] {
            do {
                try await actions.perform(.paste, urls: [target], revision: revision)
                XCTFail("Stale paste accepted")
            } catch {
                XCTAssertEqual(try Data(contentsOf: file), Data([9]))
                XCTAssertEqual(FinderClipboardItem.read(from: board)?.source, file)
            }
        }
        try await actions.perform(.paste, urls: [target], revision: board.changeCount)
        XCTAssertEqual(try Data(contentsOf: target.appending(path: "test")), Data([9]))
        XCTAssertNil(FinderClipboardItem.read(from: board))
    }

    func testRollbackPreservesReplacementAtOriginalPath() throws {
        let root = try directory()
        let target = try directory()
        let files = ["a", "b"].map { root.appending(path: $0) }
        for file in files { try Data([7]).write(to: file) }
        let items = try files.map { try FinderClipboardItem(.cut, source: $0) }
        let moved = target.appending(path: "a")
        XCTAssertThrowsError(
            try FinderFileTransfer.transfer(items, to: target, move: true) { src, dst in
                if src == files[1] {
                    try Data([8]).write(to: files[0])
                    throw CocoaError(.fileWriteNoPermission)
                }
                try FileManager.default.moveItem(at: src, to: dst)
            }
        ) { error in
            XCTAssertEqual(
                (error as? FinderFileTransfer.PartialTransfer)?.paths,
                [moved.resolvingSymlinksInPath().path])
        }
        XCTAssertEqual(try Data(contentsOf: files[0]), Data([8]))
        XCTAssertEqual(try Data(contentsOf: moved), Data([7]))
    }
}

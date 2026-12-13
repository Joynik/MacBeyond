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

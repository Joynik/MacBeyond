import AppKit
import XCTest

final class WorkflowTests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testExistingOrderKeepsPathCommandsTogether() {
        let prefs = Preferences(menuOrder: ["create", "copyPath", "terminal"])
        XCTAssertEqual(
            Array(prefs.menuActions.prefix(4)), [.create, .copyPath, .pathAs, .terminal])
    }

    func testHiddenVisibilityUsesOnlyCurrentFinderSession() {
        let now: pid_t = 120
        let state = HiddenFilesState(session: now, preference: true, visible: false)
        XCTAssertFalse(state.visibility(session: now, preference: true))
        XCTAssertTrue(state.visibility(session: now + 1, preference: true))
        let shown = HiddenFilesState(session: now, preference: false, visible: true)
        XCTAssertTrue(shown.visibility(session: now, preference: false))
    }

    func testHashSubmenuPreservesLegacyChoices() {
        var prefs = Preferences(menuOrder: ["copySHA256", "hashes"])
        XCTAssertEqual(prefs.menuActions.first, .hashes)
        XCTAssertFalse(prefs.menuActions.contains(.copySHA256))
        prefs.setVisible(false, action: .hashes)
        XCTAssertTrue(prefs.includesFormat(.sha256))
        prefs.setVisible(false, action: .copySHA256)
        prefs.setVisible(true, action: .hashes)
        XCTAssertFalse(prefs.includesFormat(.sha256))
        XCTAssertTrue(prefs.finderOptions.serviceEnabled("copySHA256"))
    }

    func testPathFormats() throws {
        let root = try folder()
        let file = root.appending(path: "a b'[x](1).txt")
        try Data().write(to: file)
        XCTAssertEqual(FileFormat.full.path(file), file.path)
        XCTAssertEqual(FileFormat.shell.path(file), "'\(root.path)/a b'\\''[x](1).txt'")
        XCTAssertEqual(FileFormat.home.path(file, home: root), "~/a b'[x](1).txt")
        XCTAssertNil(FileFormat.home.path(file, home: root.appendingPathExtension("x")))
        XCTAssertNil(FileFormat.git.path(file))
        try Data().write(to: root.appending(path: ".git"))
        XCTAssertEqual(FileFormat.git.path(file), file.lastPathComponent)
        XCTAssertEqual(FileFormat.git.path(root), ".")
        XCTAssertEqual(FileFormat.fileURL.path(file), file.absoluteString)
        XCTAssertTrue(try XCTUnwrap(FileFormat.markdown.path(file)).contains("\\[x\\]"))
        XCTAssertEqual(
            try FinderFileTransfer.output(.git, urls: [file, root]), file.lastPathComponent + "\n.")
    }

    func testChecksums() throws {
        let root = try folder()
        let file = root.appending(path: "abc")
        try Data("abc".utf8).write(to: file)
        let expected: [FileFormat: String] = [
            .sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            .md5: "900150983cd24fb0d6963f7d28e17f72",
            .sha1: "a9993e364706816aba3e25717850c26c9cd0d89d",
            .sha224: "23097d223405d8228642a477bda255b32aadbce4bda0b3f7e36c9da7",
            .sha384:
                "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7",
            .sha512:
                "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a"
                + "2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f",
            .shaThree256: "3a985da74fe225b2045c172d6bd390bd855f086e3e9d525b46bfe24511431532",
            .shaThree512:
                "b751850b1a57168a5693cd924b6b096e08f621827444f70d884f5d0240d2712e"
                + "10e116e9192af3c91a7ec57647e3934057340b4cf408d5a56592f8274eec53f0",
            // swiftlint:disable:next trailing_comma
            .crc32: "352441c2",
        ]
        for format in FileFormat.hashes {
            XCTAssertEqual(try FinderFileTransfer.output(format, urls: [file]), expected[format])
            XCTAssertThrowsError(try FinderFileTransfer.output(format, urls: [root]))
            XCTAssertEqual(Preferences().includesFormat(format), format == .sha256)
            XCTAssertEqual(FinderOptions().serviceEnabled(format.rawValue), format == .sha256)
        }
    }

    func testIndependentChoicesAndPersistence() throws {
        var prefs = Preferences()
        XCTAssertNil(prefs.finderOptions.rename)
        prefs.finderOptions.serviceVisibility["copyPath"] = false
        prefs.finderOptions.serviceVisibility["md5"] = true
        prefs.finderOptions.favorites = [FavoriteFolder(id: "/tmp")]
        XCTAssertTrue(prefs.finderOptions.activeFavorites.isEmpty)
        prefs.finderOptions.favoritesEnabled = true
        prefs.typingOptions.rules = [LayoutRule(id: "editor", layout: "ABC")]
        let directory = try folder()
        try prefs.save(to: directory)
        let saved = Preferences.load(from: directory)
        XCTAssertTrue(saved.shows(.copyPath))
        XCTAssertFalse(saved.finderOptions.serviceEnabled("copyPath"))
        XCTAssertTrue(saved.finderOptions.serviceEnabled("md5"))
        XCTAssertFalse(saved.finderOptions.includes(.md5))
        XCTAssertEqual(saved.finderOptions.activeFavorites.first?.id, "/tmp")
        XCTAssertEqual(saved.typingOptions.rules.first?.layout, "ABC")
    }

    func testPasteModesAndConflicts() {
        var prefs = Preferences()
        let command = Int(NSEvent.ModifierFlags.command.rawValue)
        prefs.typingOptions.pasteEnabled = true
        let alt = prefs.typingOptions.pasteKey
        XCTAssertTrue(
            prefs.typingOptions.plainPaste(key: 9, flags: alt.modifiers, app: "a") == true)
        prefs.typingOptions.plainDefault = true
        XCTAssertEqual(prefs.typingOptions.plainPaste(key: 9, flags: command, app: "a"), true)
        XCTAssertEqual(
            prefs.typingOptions.plainPaste(key: 9, flags: alt.modifiers, app: "a"), false)
        prefs.typingOptions.excluded = ["a"]
        XCTAssertNil(prefs.typingOptions.plainPaste(key: 9, flags: command, app: "a"))
        prefs.finderOptions.rename = alt
        XCTAssertTrue(prefs.hasShortcutConflict())
    }

    @MainActor
    func testPlainPasteRestoresOnlyUnchangedClipboard() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let actions = TypingActions()
        let item = NSPasteboardItem()
        item.setString("hi", forType: .string)
        item.setString("<b>hi</b>", forType: .html)
        board.writeObjects([item])
        XCTAssertTrue(TypingActions.accepts(board))
        XCTAssertTrue(actions.prepare(board))
        XCTAssertNil(board.string(forType: .html))
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(board.string(forType: .html), "<b>hi</b>")
        XCTAssertTrue(actions.prepare(board))
        board.clearContents()
        board.setString("new", forType: .string)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(board.string(forType: .string), "new")
        board.clearContents()
        board.writeObjects([NSURL(fileURLWithPath: "/tmp")])
        XCTAssertFalse(TypingActions.accepts(board))
    }
}

extension WorkflowTests {
    @MainActor
    func testPreferencesStorePreservesExternalChangesAndRejectsConflicts() throws {
        let directory = try folder()
        let store = PreferencesStore(directory: directory)
        var external = Preferences()
        external.language = .ukrainian
        try external.save(to: directory)
        try store.update { $0.protectQuit = true }
        XCTAssertEqual(store.current.language, .ukrainian)
        XCTAssertThrowsError(
            try store.update(checkShortcuts: true) {
                $0.protectQuit = false
                $0.finderOptions.rename = CommandHotkey(keyCode: 9, modifiers: 1 << 20, label: "V")
            })
        XCTAssertEqual(store.current.protectQuit, true)
        XCTAssertEqual(Preferences.load(from: directory).protectQuit, true)
    }

    @MainActor
    func testInversionScriptCompilesWithoutChangingSelection() throws {
        let script = try XCTUnwrap(NSAppleScript(source: FinderHotkeySelection.inversionScript))
        var error: NSDictionary?
        XCTAssertTrue(script.compileAndReturnError(&error), String(describing: error))
    }

    func testLauncherCapturesDiagnosticsOnFailure() async throws {
        do {
            try await SystemCommand.run(
                "/bin/sh", ["-c", "echo failed >&2; exit 2"], diagnostics: true)
            XCTFail("Expected a failed exit")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("failed"))
        }
    }
}

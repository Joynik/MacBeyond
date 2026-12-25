import AppKit
import XCTest

final class ReviewTests: XCTestCase {
    func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    @MainActor
    func testSymbolicLinkDoesNotOverwriteNewClipboard() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let revision = board.changeCount
        try FinderClipboardItem.copyText("new", to: board)
        try await FinderItemActions(board: board).perform(
            .copySymbolicLink, urls: [try folder()], revision: revision)
        XCTAssertEqual(board.string(forType: .string), "new")
    }

    func testQuitGuardReservesCommandQ() {
        let shortcut = CommandHotkey(keyCode: 12, modifiers: 1 << 20, label: "Q")
        var prefs = Preferences(protectQuit: true)
        prefs.commandHotkeys = ["quick.Mute Sound": shortcut]
        XCTAssertTrue(prefs.hasShortcutConflict())
        prefs.protectQuit = false
        XCTAssertFalse(prefs.hasShortcutConflict())
    }

    func testGuideDelayOverlapsShortOptionTap() {
        var prefs = Preferences()
        prefs.keyboard = KeyboardPreferences(enabled: true, keyCode: 58)
        prefs.shortcutGuide = ShortcutGuidePreferences(
            enabled: true, modifier: .option, side: .either, holdMilliseconds: 200)
        XCTAssertTrue(prefs.hasShortcutConflict())
        prefs.shortcutGuide?.holdMilliseconds = 500
        XCTAssertFalse(prefs.hasShortcutConflict())
    }

    func testTimeoutCannotReturnSuccessFromSignalHandler() async throws {
        do {
            try await SystemCommand.run(
                "/bin/sh", ["-c", "trap 'exit 0' TERM; while :; do sleep 0.02; done"],
                timeoutAfter: .milliseconds(200))
            XCTFail("Command exceeded its deadline")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .executableLoad)
            XCTAssertEqual(error.userInfo["timedOut"] as? Bool, true)
        }
    }

    @MainActor
    func testInvalidReloadKeepsLastKnownGoodConfiguration() throws {
        let root = try folder()
        try Preferences(creationEnabled: false).save(to: root)
        let store = PreferencesStore(directory: root)
        try Data("creationEnabled = [".utf8).write(to: root.appending(path: "config.toml"))
        store.reload()
        XCTAssertFalse(store.current.creationEnabled)
        XCTAssertTrue(Preferences.load(from: root).creationEnabled)
        XCTAssertThrowsError(try store.update { $0.language = .english })
    }

    func testCorruptLegacyMigrationPreservesSource() throws {
        let legacy = try folder()
        let target = try folder()
        let json = legacy.appending(path: "FinderSettings.json")
        let bytes = Data("{".utf8)
        try bytes.write(to: json)
        XCTAssertThrowsError(
            try Preferences.migrate(from: legacy, to: target, theme: nil, liquidGlass: nil))
        XCTAssertEqual(try Data(contentsOf: json), bytes)
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: target.appending(path: "config.toml").path))
    }

    func testCancelledDigestStopsReading() async throws {
        let file = try folder().appending(path: "example")
        try Data([1]).write(to: file)
        let result = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try FinderFileTransfer.output(.sha256, urls: [file])
        }
        do {
            _ = try await result.value
            XCTFail("Cancelled digest was published")
        } catch is CancellationError {}
    }
}

extension ReviewTests {
    @MainActor
    func testMoveRejectsReplacementDuringPicker() async throws {
        let root = try folder()
        let target = try folder()
        let first = root.appending(path: "a")
        let second = root.appending(path: "b")
        try Data([0]).write(to: first)
        try Data([1]).write(to: second)
        let actions = FinderItemActions(chooseDestination: { _, _ in
            try FileManager.default.moveItem(at: second, to: root.appending(path: "old"))
            try Data([2]).write(to: second)
            return target
        })
        do {
            try await actions.perform(.moveTo, urls: [first, second])
            XCTFail("Moved first replacement")
        } catch let error as CocoaError { XCTAssertEqual(error.code, .fileReadNoSuchFile) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [])
        XCTAssertEqual(try Data(contentsOf: first), Data([0]))
        XCTAssertEqual(try Data(contentsOf: second), Data([2]))
    }

    @MainActor
    func testCancelLinkStopsBatch() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let root = try folder()
        let target = try folder()
        let files = ["one", "two", "three"].map { root.appending(path: $0) }
        for file in files { try Data().write(to: file) }
        try Data([8]).write(to: target.appending(path: "one"))
        try FinderClipboardItem.write(
            files.map { try FinderClipboardItem(.symbolicLink, source: $0) }, to: board)
        let actions = FinderItemActions(board: board, renameLink: { _ in nil })
        try await actions.perform(.pasteSymbolicLink, urls: [target], revision: board.changeCount)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), ["one"])
    }
}

extension ReviewTests {
    func testFileProgressIncludesFullAndPartialChunks() throws {
        let root = try folder()
        let file = root.appending(path: "data")
        try Data(repeating: 1, count: 1_048_589).write(to: file)
        for format in [FileFormat.sha256, .sha224, .crc32] {
            var counter = FileCounter()
            _ = try FinderFileTransfer.output(format, urls: [file, file], counter: &counter)
            XCTAssertEqual(counter.completed, 2)
            XCTAssertEqual(counter.bytes, 2_097_178)
        }
    }

    @MainActor
    func testDelayedHashOffersManualCopyAndDismissal() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let file = try folder().appending(path: "empty")
        try Data().write(to: file)
        let actions = FinderItemActions(board: board)
        let revision = board.changeCount
        try FinderClipboardItem.copyText("keep", to: board)
        try await actions.performExtra(
            FinderRequest(format: .sha256, clipboardRevision: revision, folder: file),
            preferences: Preferences())
        XCTAssertEqual(board.string(forType: .string), "keep")
        XCTAssertTrue(actions.operations.jobs.isEmpty)
        try actions.operations.copyPending(to: board)
        XCTAssertEqual(
            board.string(forType: .string),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertNil(actions.operations.pending)
        actions.operations.offer("later", format: .sha256)
        actions.operations.dismiss()
        XCTAssertNil(actions.operations.pending)
    }

    func testNestedGitWorktreesUseNearestRoot() throws {
        let root = try folder()
        let inner = root.appending(path: "sub", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: false)
        try Data().write(to: root.appending(path: ".git"))
        try Data().write(to: inner.appending(path: ".git"))
        let files =
            [root.appending(path: "one")] + ["two", "three"].map { inner.appending(path: $0) }
        for file in files { try Data().write(to: file) }
        XCTAssertEqual(try FinderFileTransfer.output(.git, urls: files), "one\ntwo\nthree")
    }

    func testExpiredMenuTagNeverTriggersANewCommand() {
        var tags = FinderMenuTags()
        let first = tags.add("removed")
        tags.beginMenu()
        let second = tags.add("other")
        tags.beginMenu()
        XCTAssertNil(tags[first])
        XCTAssertEqual(tags[second], "other")
        XCTAssertNotEqual(first, tags.add("new"))
    }
}

extension ReviewTests {
    @MainActor
    func testKeepAwakeReschedulesAndReleasesOnlyOwnToken() throws {
        var now = ContinuousClock.now
        var acquired = 0
        var released: [UInt32] = []
        let awake = KeepAwake(
            acquire: {
                acquired += 1
                return 42
            },
            release: {
                released.append($0)
                return true
            }, now: { now })
        try awake.start(minutes: 15)
        now += .seconds(61)
        try awake.refresh()
        XCTAssertEqual(awake.remainingMinutes, 14)
        try awake.start(minutes: 30)
        now += .seconds(900)
        try awake.refresh()
        XCTAssertEqual(awake.remainingMinutes, 15)
        XCTAssertEqual(acquired, 1)
        XCTAssertTrue(released.isEmpty)
        now += .seconds(900)
        try awake.refresh()
        XCTAssertFalse(awake.active)
        XCTAssertEqual(released, [42])
        try awake.start(minutes: 60)
        try awake.stop()
        now += .seconds(4000)
        try awake.refresh()
        XCTAssertEqual(released, [42, 42])
        try awake.start()
        XCTAssertNil(awake.remainingMinutes)
        try awake.stop()
    }

    func testEjectDoesNotBlockMute() {
        var actions = ActionAvailability()
        XCTAssertTrue(actions.begin(.eject))
        XCTAssertTrue(actions.begin(.muteMicrophone))
        XCTAssertFalse(actions.begin(.eject))
        actions.end(.eject)
        XCTAssertTrue(actions.begin(.eject))
        XCTAssertTrue(actions.begin(.clearAll))
        XCTAssertFalse(actions.begin(.clearVisible))
    }

    @MainActor
    func testPartialMuteRollsBackAndRestoresAllChannels() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let backup = VolumeBackup(uid: "test", input: false, defaults: defaults)
        let original: [Float] = [0.3, 0.8]
        var levels = original
        do {
            try await backup.toggle(levels: levels) { index, value in
                if index == 1 { throw CocoaError(.fileWriteUnknown) }
                levels[index] = value
            } verify: { _ in
                XCTFail("Incomplete write")
            }
            XCTFail("Channel failure was ignored")
        } catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteUnknown) }
        XCTAssertEqual(levels, original)
        XCTAssertFalse(VolumeBackup.matches([0.3, 0], target: original))
        levels[0] = 0
        for expected in [[Float(0), 0], original] {
            try await backup.toggle(levels: levels) {
                levels[$0] = $1
            } verify: { target in
                XCTAssertEqual(target, expected)
                XCTAssertEqual(levels, expected)
            }
        }
        XCTAssertNil(backup.load(count: 2))
    }
}

extension ReviewTests {
    func testFastExitBeforeOutputReaderStarts() async throws {
        for value in 0..<30 {
            let result = try await SystemCommand.run("/bin/echo", [String(value)], capture: true)
            XCTAssertEqual(String(data: result, encoding: .utf8), "\(value)\n")
        }
    }
}

extension ReviewTests {
    func testDiagnosticsReportScopeConflictsAndPermissions() throws {
        let key = CommandHotkey(keyCode: 12, modifiers: 1 << 20, label: "Q")
        var prefs = Preferences(copyPathEnabled: false, protectQuit: true)
        prefs.commandHotkeys = ["finder.copyPath": key]
        let matches = ShortcutDiagnostics.matches(key, in: prefs)
        XCTAssertEqual(matches.map(\.id), ["quit", "finder.copyPath"])
        XCTAssertEqual(matches.first?.scope, .global)
        let hidden = try XCTUnwrap(matches.last)
        XCTAssertEqual(hidden.scope, .finder)
        XCTAssertEqual(hidden.missing(access: true, monitoring: true), ["Command disabled"])
        XCTAssertFalse(ShortcutDiagnostics.conflict(matches, in: prefs))
        prefs.copyPathEnabled = true
        XCTAssertTrue(
            ShortcutDiagnostics.conflict(ShortcutDiagnostics.matches(key, in: prefs), in: prefs))
        let option = CommandHotkey(keyCode: 58, modifiers: 0, label: "⌥")
        prefs.keyboard = KeyboardPreferences(enabled: true, keyCode: 58)
        prefs.shortcutGuide = ShortcutGuidePreferences(
            enabled: true, modifier: .option, side: .left)
        let gestures = ShortcutDiagnostics.matches(option, in: prefs)
        XCTAssertEqual(gestures.map(\.id), ["layout", "guide"])
        XCTAssertFalse(ShortcutDiagnostics.conflict(gestures, in: prefs))
        let guide = try XCTUnwrap(gestures.last)
        XCTAssertEqual(
            guide.missing(access: false, monitoring: false),
            ["Hotkeys Require Accessibility", "Input Monitoring Required"])
        prefs.shortcutGuide?.holdMilliseconds = 300
        XCTAssertTrue(ShortcutDiagnostics.conflict(gestures, in: prefs))
    }

    @MainActor
    func testApplyOnlyValidChangesAndMergeExternalEdits() throws {
        let root = try folder()
        let store = PreferencesStore(directory: root)
        var applied: [Preferences] = []
        store.didApply = { applied.append($0) }
        var prefs = Preferences()
        prefs.hiddenQuickActions = ["Mute Sound"]
        try prefs.save(to: root)
        XCTAssertTrue(store.reload())
        XCTAssertEqual(applied.last?.hiddenQuickActions, ["Mute Sound"])
        prefs.hiddenQuickActions = ["Night Shift"]
        try prefs.save(to: root)
        try store.update { $0.setQuickAction("Keep Awake", enabled: false) }
        XCTAssertEqual(applied.last?.hiddenQuickActions, ["Keep Awake", "Night Shift"])
        try Data("broken = [".utf8).write(to: root.appending(path: "config.toml"))
        XCTAssertFalse(store.reload())
        XCTAssertEqual(applied.count, 2)
    }

    func testCancelDuringDigestLeavesFileIncomplete() async throws {
        let file = try folder().appending(path: "long")
        try Data(repeating: 1, count: 3_145_728).write(to: file)
        try await Task.detached {
            var counter = FileCounter { _, _ in withUnsafeCurrentTask { $0?.cancel() } }
            do {
                _ = try FinderFileTransfer.output(.sha224, urls: [file], counter: &counter)
                XCTFail("Reading continued after cancellation")
            } catch is CancellationError {
                XCTAssertEqual(counter.completed, 0)
                XCTAssertGreaterThan(counter.bytes, 0)
                XCTAssertLessThan(counter.bytes, 3_145_728)
            }
        }.value
    }

    func testStopAfterCurrentMovePreservesCompletedFiles() async throws {
        let root = try folder()
        let target = try folder()
        let items = try ["one", "two"].map { name in
            let file = root.appending(path: name)
            try Data(name.utf8).write(to: file)
            return try FinderClipboardItem(.cut, source: file)
        }
        try await Task.detached {
            var counter = FileCounter { _, _ in withUnsafeCurrentTask { $0?.cancel() } }
            try FinderFileTransfer.transfer(items, to: target, move: true, counter: &counter)
            XCTAssertEqual(counter.completed, 1)
        }.value
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), ["one"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["two"])
    }
}

extension ReviewTests {
    func testDiagnosticsSeparatePasteTargets() {
        let paste = CommandHotkey(keyCode: 9, modifiers: 1 << 20, label: "V")
        var prefs = Preferences(pasteAsFile: true)
        prefs.typingOptions = TypingOptions(pasteEnabled: true, plainDefault: true)
        let matches = ShortcutDiagnostics.matches(paste, in: prefs)
        XCTAssertEqual(
            matches.filter { $0.scope == .finder }.map(\.title),
            ["Paste Cut Item", "Paste Text or Images as Files with ⌘V"])
        XCTAssertEqual(matches.filter { $0.scope == .paste }.map(\.title), ["Plain Text"])
        XCTAssertFalse(ShortcutDiagnostics.conflict(matches, in: prefs))
    }
}

extension ReviewTests {
    @MainActor
    func testClosingEarlierResultKeepsNextResult() throws {
        let operations = FileOperations()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        operations.offer("first", format: .sha256)
        let selected = try XCTUnwrap(operations.pending)
        operations.offer("second", format: .crc32)
        operations.dismiss(selected.id)
        try operations.copyPending(selected, to: board)
        XCTAssertEqual(board.string(forType: .string), "first")
        XCTAssertEqual(operations.pending?.text, "second")
    }
}

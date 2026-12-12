import XCTest

final class MacBeyondTests: XCTestCase {
    func testSeparateWindowGroupsKeepPreviousPlacementAndRelativeOrder() {
        let legacy = QuickActionOrder(
            groups: ["Sound", "Applications and Windows", "Keyboard"],
            commands: ["Applications and Windows": ["Quit", "Restore", "Open", "Minimize"]])
        let updated = legacy.withSeparateWindowGroups()
        XCTAssertEqual(updated.groups, ["Sound", "Applications", "Windows", "Keyboard"])
        XCTAssertEqual(
            QuickActionOrder.ordered(
                ["Minimize", "Restore"], using: updated.commands["Windows"] ?? []),
            ["Restore", "Minimize"])
        XCTAssertEqual(
            QuickActionOrder.ordered(
                ["Open", "Quit"], using: updated.commands["Applications"] ?? []),
            ["Quit", "Open"])
    }

    func testCommandHotkeyStartsUnassignedAndPersistsExactCombination() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        var preferences = Preferences()
        try preferences.save(to: directory)
        XCTAssertNil(Preferences.load(from: directory).commandHotkeys)

        let shortcut = CommandHotkey(keyCode: 46, modifiers: 786_432, label: "M")
        let id = "quick.Open Activity Monitor"
        preferences.commandHotkeys = [id: shortcut]
        try preferences.save(to: directory)
        let saved = try XCTUnwrap(Preferences.load(from: directory).commandHotkeys?[id])
        XCTAssertTrue(saved.matches(keyCode: 46, modifiers: 786_432))
        XCTAssertFalse(saved.matches(keyCode: 46, modifiers: 262_144))
        var keyboard = KeyboardPreferences()
        keyboard.enabled = true
        keyboard.keyCode = 46
        keyboard.modifiers = 786_432
        XCTAssertTrue(saved.conflicts(with: keyboard, guide: nil))
        keyboard.enabled = false
        XCTAssertFalse(saved.conflicts(with: keyboard, guide: nil))
    }

    func testQuickActionOrderPersistsAndIncludesNewDefaults() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        var preferences = Preferences()
        preferences.quickActionOrder = QuickActionOrder(
            groups: QuickActionOrder.moving(
                "Sound", relativeTo: "Keyboard", after: false,
                in: ["Keyboard", "Sound"]),
            commands: [
                "Sound": QuickActionOrder.moving(
                    "Sound", relativeTo: "Microphone", after: true,
                    in: ["Sound", "Microphone"])
            ])
        try preferences.save(to: directory)
        let order = try XCTUnwrap(Preferences.load(from: directory).quickActionOrder)
        XCTAssertEqual(
            QuickActionOrder.ordered(["Keyboard", "Sound", "Power"], using: order.groups),
            ["Sound", "Keyboard", "Power"])
        XCTAssertEqual(order.commands["Sound"], ["Microphone", "Sound"])
        XCTAssertEqual(
            QuickActionOrder.moving(
                "Keyboard", relativeTo: "Sound", after: false,
                in: ["Sound", "Microphone"]), ["Sound", "Microphone"])
    }

    func testHiddenQuickActionsRoundTripThroughTOML() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }

        var preferences = Preferences()
        try preferences.save(to: directory)
        XCTAssertNil(Preferences.load(from: directory).hiddenQuickActions)

        preferences.hiddenQuickActions = ["Dark Mode", "Keep Awake"]
        try preferences.save(to: directory)
        XCTAssertEqual(
            Preferences.load(from: directory).hiddenQuickActions, ["Dark Mode", "Keep Awake"])
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testFilePresetsCreateEmptyFilesWithTheirExtensions() throws {
        let directory = try temporaryDirectory()
        let custom = Preset(name: "Settings", fileExtension: "ini")
        let presets = Preset.defaults.filter { $0.id != "folder" } + [custom]

        for preset in presets {
            let file = try CreateItem.run(preset, in: directory, language: .system)
            XCTAssertEqual(file.pathExtension, preset.fileExtension)
            XCTAssertTrue(try Data(contentsOf: file).isEmpty, file.lastPathComponent)
        }
    }

    func testDuplicateFilePreservesExistingContents() throws {
        let directory = try temporaryDirectory()
        let preset = Preset(name: "Notes", fileExtension: "txt")
        let existing = directory.appending(path: "Notes.txt")
        let contents = Data("Keep me".utf8)
        try contents.write(to: existing)

        let newFile = try CreateItem.run(preset, in: directory, language: .system)

        XCTAssertEqual(newFile.lastPathComponent, "Notes 2.txt")
        XCTAssertEqual(try Data(contentsOf: existing), contents)
        XCTAssertTrue(try Data(contentsOf: newFile).isEmpty)
    }

    func testDuplicateFolderCreatesAnotherDirectory() throws {
        let directory = try temporaryDirectory()
        let preset = try XCTUnwrap(Preset.defaults.first { $0.id == "folder" })

        let first = try CreateItem.run(preset, in: directory, language: .system)
        let second = try CreateItem.run(preset, in: directory, language: .system)

        XCTAssertEqual(second.lastPathComponent, "\(preset.title()) 2")
        for folder in [first, second] {
            XCTAssertEqual(try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory, true)
        }
    }

    func testInvalidFileNameIsRejected() throws {
        let directory = try temporaryDirectory()
        let preset = Preset(name: "parent/child", fileExtension: "txt")

        let create = { try CreateItem.run(preset, in: directory, language: .system) }
        XCTAssertThrowsError(try create()) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileWriteInvalidFileName)
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    func testPreferencesSaveAndReloadCustomPreset() throws {
        let directory = try temporaryDirectory()
        let preset = Preset(name: "Settings", fileExtension: "ini", icon: .text, enabled: false)
        try Preferences(creationEnabled: false, presets: [preset], language: .russian).save(
            to: directory)

        let saved = Preferences.load(from: directory)
        let actual = try XCTUnwrap(saved.presets.first)

        XCTAssertFalse(saved.creationEnabled)
        XCTAssertEqual(saved.language, .russian)
        XCTAssertEqual(saved.presets.count, 1)
        XCTAssertEqual(actual.id, preset.id)
        XCTAssertEqual(actual.name, preset.name)
        XCTAssertEqual(actual.fileExtension, preset.fileExtension)
        XCTAssertEqual(actual.icon, preset.icon)
        XCTAssertFalse(actual.enabled)
    }

    func testTerminalPreferencePersistsWithoutChangingCreatePresets() throws {
        let directory = try temporaryDirectory()
        let presets = Preset.defaults
        let settings = Preferences(presets: presets, terminal: .cmux)
        try settings.save(to: directory)

        let restored = Preferences.load(from: directory)
        XCTAssertEqual(restored.terminal, .cmux)
        XCTAssertEqual(restored.presets.map(\.id), presets.map(\.id))
    }

    func testQueuedCreateRequestFromPreviousBuildStillDecodes() throws {
        let data = Data(#"{"presetID":"txt","folder":"file:///private/tmp/"}"#.utf8)
        let request = try JSONDecoder().decode(FinderRequest.self, from: data)
        XCTAssertEqual(request.presetID, "txt")
        XCTAssertEqual(request.folder.path, "/private/tmp")
        XCTAssertNil(request.terminal)
    }

    func testLegacySettingsMigrateOnceWithoutReplacingTOML() throws {
        let legacy = try temporaryDirectory()
        let target = try temporaryDirectory()
        let previous = Data(#"{"creationEnabled":false,"presets":[]}"#.utf8)
        try previous.write(to: legacy.appending(path: "FinderSettings.json"))

        try Preferences.migrate(from: legacy, to: target, theme: .dark, liquidGlass: false)
        let migrated = Preferences.load(from: target)
        XCTAssertFalse(migrated.creationEnabled)
        XCTAssertTrue(migrated.presets.isEmpty)
        XCTAssertEqual(migrated.theme, .dark)
        XCTAssertEqual(migrated.liquidGlass, false)

        try Preferences.migrate(from: legacy, to: target, theme: .light, liquidGlass: true)
        XCTAssertEqual(Preferences.load(from: target).theme, .dark)
        XCTAssertEqual(
            try Data(contentsOf: legacy.appending(path: "FinderSettings.json")), previous)
    }

    func testMenuOrderVisibilityAndNativeTerminalPersistInTOML() throws {
        let directory = try temporaryDirectory()
        var preferences = Preferences(terminal: .macOS, terminalEnabled: false)
        preferences.moveMenuAction(.copyPath, relativeTo: .create, after: false)
        try preferences.save(to: directory)

        let restored = Preferences.load(from: directory)
        XCTAssertEqual(Array(restored.menuActions.prefix(3)), [.copyPath, .create, .terminal])
        XCTAssertFalse(restored.shows(.terminal))
        XCTAssertTrue(restored.shows(.copyPath))
        XCTAssertEqual(restored.terminal, .macOS)
    }

    func testInvalidTOMLIsNotOverwritten() throws {
        let directory = try temporaryDirectory()
        let file = directory.appending(path: "config.toml")
        let invalid = Data("creationEnabled = [".utf8)
        try invalid.write(to: file)

        XCTAssertThrowsError(try Preferences().save(to: directory))
        XCTAssertEqual(try Data(contentsOf: file), invalid)
    }

    func testReorderedPresetsKeepTheirOrderAfterSaving() throws {
        let directory = try temporaryDirectory()
        let first = Preset(name: "First", fileExtension: "txt")
        let second = Preset(name: "Second", fileExtension: "md")
        let custom = Preset(name: "Custom", fileExtension: "ini")
        var preferences = Preferences(presets: [first, second, custom])

        preferences.movePreset(custom.id, relativeTo: first.id, after: false)
        XCTAssertEqual(preferences.presets.map(\.id), [custom.id, first.id, second.id])
        preferences.movePreset(first.id, relativeTo: second.id, after: true)
        preferences.movePreset(first.id, relativeTo: second.id, after: true)
        try preferences.save(to: directory)

        let saved = Preferences.load(from: directory)
        XCTAssertEqual(saved.presets.map(\.id), [custom.id, second.id, first.id])
    }

    func testCorruptPreferencesFallBackToDefaults() throws {
        let directory = try temporaryDirectory()
        try Data("invalid JSON".utf8).write(to: directory.appending(path: "FinderSettings.json"))

        let saved = Preferences.load(from: directory)

        XCTAssertTrue(saved.creationEnabled)
        XCTAssertEqual(saved.presets.map(\.id), Preset.defaults.map(\.id))
    }
}

extension MacBeyondTests {
    func testRequestExpiresAndCannotReplay() throws {
        let folder = try temporaryDirectory()
        let file = folder.appending(path: "request.json")
        let payload = try JSONEncoder().encode(FinderRequest(presetID: "txt", folder: folder))
        try payload.write(to: file)
        XCTAssertEqual(try FinderRequest.consume(file)?.presetID, "txt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        try payload.write(to: file)
        XCTAssertNil(try FinderRequest.consume(file, now: Date().addingTimeInterval(65)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        try Data("bad".utf8).write(to: file)
        XCTAssertNil(try FinderRequest.consume(file))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testTemporaryReadFailureRetriesAndStops() async throws {
        var calls = 0
        let folder = try temporaryDirectory()
        let request = try await FinderRequest.readWithRetry {
            calls += 1
            if calls == 1 { throw CocoaError(.fileReadUnknown) }
            return FinderRequest(presetID: "txt", folder: folder)
        }
        XCTAssertEqual(request?.presetID, "txt")
        XCTAssertEqual(calls, 2)
        calls = 0
        do {
            _ = try await FinderRequest.readWithRetry {
                calls += 1
                throw CocoaError(.fileReadUnknown)
            }
            XCTFail("Expected a persistent error")
        } catch {
            XCTAssertEqual(calls, 3)
        }
    }

    func testExistingCommandBlocksKeyboardAndGuideAssignments() {
        var preferences = Preferences()
        preferences.commandHotkeys = [
            "finder.cut": CommandHotkey(keyCode: 7, modifiers: 8, label: "X")
        ]
        preferences.keyboard = KeyboardPreferences(enabled: true, keyCode: 7, modifiers: 8)
        XCTAssertTrue(preferences.hasShortcutConflict())
        preferences.keyboard?.enabled = false
        XCTAssertFalse(preferences.hasShortcutConflict())
        preferences.shortcutGuide = ShortcutGuidePreferences(
            enabled: true, keyCode: 7, modifiers: 8)
        XCTAssertTrue(preferences.hasShortcutConflict())
        preferences.shortcutGuide?.modifiers = 4
        XCTAssertFalse(preferences.hasShortcutConflict())
        preferences.keyboard?.enabled = true
        preferences.keyboard?.modifiers = 4
        XCTAssertTrue(preferences.hasShortcutConflict())
    }

    func testAudioControlsRequireFullCoverage() {
        XCTAssertEqual(AudioControls.elements(count: 8) { $0 != 0 }, Array(1...8))
        XCTAssertTrue(AudioControls.elements(count: 8) { (1...2).contains($0) }.isEmpty)
        XCTAssertEqual(AudioControls.elements(count: 8) { _ in true }, [0])
        XCTAssertTrue(AudioControls.elements(count: 0) { _ in false }.isEmpty)
    }

    func testVolumeBackupSurvivesRecreationAndSeparatesDevices() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        VolumeBackup(uid: "a", input: true, defaults: defaults).save([0.3, 0.8])
        let restored = VolumeBackup(uid: "a", input: true, defaults: defaults)
        XCTAssertEqual(restored.load(count: 2), [0.3, 0.8])
        XCTAssertNil(restored.load(count: 3))
        XCTAssertNil(VolumeBackup(uid: "b", input: true, defaults: defaults).load(count: 2))
        XCTAssertNil(VolumeBackup(uid: "a", input: false, defaults: defaults).load(count: 2))
        restored.clear()
        XCTAssertNil(restored.load(count: 2))
    }
}

extension MacBeyondTests {
    func testCommandOutputAndTimeout() async throws {
        let data = try await SystemCommand.run("/bin/echo", ["done"], capture: true)
        XCTAssertEqual(String(bytes: data, encoding: .utf8), "done\n")
        do {
            try await SystemCommand.run("/bin/sleep", ["5"], timeoutAfter: .milliseconds(100))
            XCTFail("Expected the timeout to terminate sleep")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .executableLoad)
        }
    }
}

extension MacBeyondTests {
    func testLocalizationKeysAndHelpText() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Resources")
        var expected: Set<String>?
        for locale in ["en", "ru", "uk"] {
            let file = resources.appending(path: "\(locale).lproj/Localizable.strings")
            let table = try XCTUnwrap(
                PropertyListSerialization.propertyList(
                    from: Data(contentsOf: file), format: nil) as? [String: String])
            let keys = Set(table.keys)
            if let expected { XCTAssertEqual(keys, expected, locale) }
            expected = keys
            XCTAssertNotNil(table["Finder Hotkeys Help"])
            for (key, text) in table {
                XCTAssertFalse(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, key)
                if key.lowercased().hasSuffix("help") { XCTAssertNotEqual(key, text, locale) }
            }
        }
    }
}

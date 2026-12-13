import XCTest

final class KeyboardTests: XCTestCase {
    func testExclusiveLayoutModesAfterReload() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var keyboard = KeyboardPreferences(
            enabled: true, extraLayoutIDs: ["uk"], hideSystemBadge: true, showLanguageBadge: true)
        for active in [false, true, false] {
            keyboard.switchMode(toMacBeyond: active, systemHidden: keyboard.hidesSystemBadge)
            var preferences = Preferences()
            preferences.keyboard = keyboard
            try preferences.save(to: directory)
            keyboard = try XCTUnwrap(Preferences.load(from: directory).keyboard)
            XCTAssertEqual(keyboard.mode, active ? .macBeyond : .system)
            XCTAssertEqual(keyboard.activeLayoutIDs, active ? [] : ["uk"])
            XCTAssertEqual(keyboard.hidesSystemBadge, active)
            XCTAssertEqual(keyboard.showsBadge, active)
        }
    }

    func testSystemModeSuppressesBadgeAndPreservesLayoutChoices() {
        var settings = KeyboardPreferences(
            enabled: true, sourceIDs: ["en", "ru"], extraLayoutIDs: ["uk"],
            keyCode: 61, showLanguageBadge: true)
        settings.switchMode(toMacBeyond: false, systemHidden: true)
        XCTAssertFalse(settings.showsBadge)
        XCTAssertEqual(settings.extraLayoutIDs, ["uk"])
        settings.switchMode(toMacBeyond: true, systemHidden: false)
        XCTAssertTrue(settings.showsBadge)
        XCTAssertEqual(settings.hideSystemBadge, true)
        XCTAssertEqual(settings.sourceIDs, ["en", "ru"])
        XCTAssertEqual(settings.keyCode, 61)
        settings.clearShortcut()
        settings.switchMode(toMacBeyond: true, systemHidden: false)
        XCTAssertEqual(settings.keyCode, 63)
    }

    func testClearShortcutKeepsAdditionalLayouts() throws {
        var keyboard = KeyboardPreferences(enabled: true, extraLayoutIDs: ["uk"], keyLabel: "Fn")
        keyboard.modifiers = 1
        keyboard.clearShortcut()
        XCTAssertFalse(keyboard.hasShortcut)
        XCTAssertFalse(keyboard.enabled)
        XCTAssertEqual(keyboard.modifiers, 0)
        XCTAssertNil(keyboard.keyLabel)
        XCTAssertEqual(keyboard.extraLayoutIDs, ["uk"])
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var preferences = Preferences()
        preferences.keyboard = keyboard
        try preferences.save(to: directory)
        XCTAssertEqual(Preferences.load(from: directory).keyboard, keyboard)
    }

    func testBadgeTransparencyLimitsAndPersistence() throws {
        var settings = KeyboardPreferences()
        XCTAssertEqual(settings.badgeOpacity, 0.70, accuracy: 0.001)
        settings.badgeTransparency = -1
        XCTAssertEqual(settings.badgeOpacity, 1)
        settings.badgeTransparency = 100
        XCTAssertEqual(settings.badgeOpacity, 0.2, accuracy: 0.001)
        settings.badgeTransparency = 46
        let data = try JSONEncoder().encode(settings)
        let restored = try JSONDecoder().decode(KeyboardPreferences.self, from: data)
        XCTAssertEqual(restored.badgeOpacity, 0.54, accuracy: 0.001)
    }

    func testBadgeSizeAndDuration() throws {
        var settings = KeyboardPreferences()
        XCTAssertEqual(settings.badgeScale, 1)
        XCTAssertEqual(settings.holdMilliseconds, 650)
        settings.badgeSizePercent = 0
        settings.badgeDurationMilliseconds = 0
        XCTAssertEqual(settings.badgeScale, 0.5)
        XCTAssertEqual(settings.holdMilliseconds, 100)
        settings.badgeSizePercent = 500
        settings.badgeDurationMilliseconds = 5000
        XCTAssertEqual(settings.badgeScale, 2)
        XCTAssertEqual(settings.holdMilliseconds, 2850)
        let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let frame = LanguageBadge.centeredFrame(on: screen, scale: settings.badgeScale)
        XCTAssertEqual(frame, CGRect(x: 888, y: 488, width: 144, height: 104))
        settings.badgeSizePercent = 135
        settings.badgeDurationMilliseconds = 1250
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(KeyboardPreferences.self, from: data), settings)
    }

    func testCenterBadgePlacement() {
        let main = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let left = CGRect(x: -1440, y: 100, width: 1440, height: 900)
        let window = CGRect(x: -700, y: 200, width: 800, height: 600)
        XCTAssertEqual(LanguageBadge.displayIndex(for: window, screens: [main, left]), 1)
        XCTAssertEqual(
            LanguageBadge.centeredFrame(on: left),
            CGRect(x: -756, y: 524, width: 72, height: 52))
        XCTAssertNil(LanguageBadge.displayIndex(for: window, screens: []))
    }

    func testSwitchingUsesSelectedOrderAndFallsBackToFirstSource() {
        var settings = KeyboardPreferences()
        settings.sourceIDs = ["en", "ru", "uk"]
        let available = ["ru", "uk", "en", "pl"]

        XCTAssertEqual(settings.nextSource(after: "pl", available: available), "en")
        XCTAssertEqual(settings.nextSource(after: "en", available: available), "ru")
        XCTAssertEqual(settings.nextSource(after: "ru", available: available), "uk")
        XCTAssertEqual(settings.nextSource(after: "uk", available: available), "en")
        XCTAssertEqual(settings.nextSource(after: "en", available: ["en", "uk"]), "uk")
        XCTAssertNil(settings.nextSource(after: "en", available: ["en", "pl"]))
    }

    func testRapidSwitchUsesPendingLayoutWhileSystemStillReportsPreviousLayout() {
        let pair = ["en", "ru"]
        let settings = KeyboardPreferences(sourceIDs: pair)
        let first = settings.nextSource(after: "en", available: pair)
        XCTAssertEqual(first, "ru")
        XCTAssertEqual(settings.nextSource(after: "en", pending: first, available: pair), "en")
    }

    func testShortAndLongPressTriggerOnRelease() {
        var press = KeyboardPress()
        press.start(at: 0)
        XCTAssertTrue(press.release(at: 100_000_000, gesture: .tap))
        press.start(at: 200_000_000)
        XCTAssertFalse(press.release(at: 700_000_000, gesture: .tap))
        press.start(at: 800_000_000)
        XCTAssertTrue(press.release(at: 1_300_000_000, gesture: .hold))
    }

    func testDoublePressRequiresTwoUninterruptedTaps() {
        var press = KeyboardPress()
        press.start(at: 0)
        XCTAssertFalse(press.release(at: 100_000_000, gesture: .doubleTap))
        press.cancel()
        press.start(at: 200_000_000)
        XCTAssertFalse(press.release(at: 300_000_000, gesture: .doubleTap))
        press.start(at: 400_000_000)
        XCTAssertTrue(press.release(at: 500_000_000, gesture: .doubleTap))
        press.start(at: 600_000_000)
        XCTAssertFalse(press.release(at: 700_000_000, gesture: .doubleTap))
    }

    func testShortcutAndSourceOrderPersistInTOML() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var preferences = Preferences()
        preferences.keyboard = KeyboardPreferences(
            enabled: true, sourceIDs: ["ru", "en"], extraLayoutIDs: ["uk"],
            activateExtraLayout: false, keyCode: 61, showLanguageBadge: true,
            badgeTransparency: 45, badgeSizePercent: 125, badgeDurationMilliseconds: 900,
            gesture: .doubleTap)
        try preferences.save(to: directory)
        let file = directory.appending(path: "config.toml")
        let original = try String(contentsOf: file, encoding: .utf8)
        let legacy = original.replacingOccurrences(
            of: "[keyboard]", with: "[keyboard]\nbadgeAtCaret = true")
        XCTAssertNotEqual(original, legacy)
        try legacy.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(Preferences.load(from: directory).keyboard, preferences.keyboard)
    }
}

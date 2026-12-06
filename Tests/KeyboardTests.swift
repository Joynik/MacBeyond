import XCTest

final class KeyboardTests: XCTestCase {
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
            enabled: true, sourceIDs: ["ru", "en"], keyCode: 61, gesture: .doubleTap)
        try preferences.save(to: directory)
        XCTAssertEqual(Preferences.load(from: directory).keyboard, preferences.keyboard)
    }
}

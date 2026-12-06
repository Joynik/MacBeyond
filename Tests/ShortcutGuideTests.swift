import XCTest

final class ShortcutGuideTests: XCTestCase {
    func testRightCommandIsDefaultAndEitherSideAcceptsBothKeys() {
        var settings = ShortcutGuidePreferences()
        XCTAssertFalse(settings.accepts(55))
        XCTAssertTrue(settings.accepts(54))
        settings.side = .either
        XCTAssertTrue(settings.accepts(55))
        XCTAssertTrue(settings.accepts(54))
        XCTAssertFalse(settings.accepts(59))
    }

    func testOrdinaryCommandShortcutCancelsPendingGuide() {
        var hold = ShortcutGuideHold()
        XCTAssertEqual(hold.press(54, matches: true), .arm)
        XCTAssertEqual(hold.press(8, matches: false), .dismiss)
        XCTAssertFalse(hold.show())
    }

    func testReleaseHidesGuideEvenAfterAdditionalModifiers() {
        var hold = ShortcutGuideHold()
        XCTAssertEqual(hold.press(54, matches: true), .arm)
        XCTAssertTrue(hold.show())
        XCTAssertEqual(hold.press(60, matches: false), .none)
        XCTAssertEqual(hold.release(60), .none)
        XCTAssertEqual(hold.press(8, matches: false), .none)
        XCTAssertEqual(hold.release(54), .dismiss)
        XCTAssertFalse(hold.show())
    }

    func testReleasingModifierFromRecordedChordHidesGuide() {
        var hold = ShortcutGuideHold()
        XCTAssertEqual(hold.press(8, matches: true), .arm)
        XCTAssertTrue(hold.show())
        XCTAssertEqual(hold.release(54, requiredModifiersHeld: false), .dismiss)
    }
}

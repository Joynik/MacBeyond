import XCTest

final class CleaningExitGestureTests: XCTestCase {
    func testExitsOnlyAfterFifthRelease() {
        var gesture = CleaningExitGesture()
        for index in 0..<5 {
            let time = UInt64(index) * 200_000_000
            XCTAssertFalse(gesture.update(pressed: true, at: time))
            XCTAssertFalse(gesture.update(pressed: true, at: time + 10))
            XCTAssertEqual(gesture.update(pressed: false, at: time + 20), index == 4)
        }
    }

    func testPauseAndAnUnrelatedKeyBreakSequence() {
        var gesture = CleaningExitGesture()
        for base in [UInt64(0), 3_000_000_000, 4_000_000_000] {
            for index in 0..<4 {
                let time = base + UInt64(index) * 50_000_000
                XCTAssertFalse(gesture.update(pressed: true, at: time))
                XCTAssertFalse(gesture.update(pressed: false, at: time + 20))
            }
            if base == 3_000_000_000 { gesture.interrupt() }
        }
    }
}

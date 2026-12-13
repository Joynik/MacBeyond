import XCTest

final class BehaviorTests: XCTestCase {
    func testQuitRequiresTwoDistinctPressesInSameAppWithinOneSecond() {
        var guardState = QuitProtection()
        XCTAssertFalse(guardState.allowsQuit(pid: 1, time: 0, repeated: false))
        XCTAssertFalse(guardState.allowsQuit(pid: 1, time: 100, repeated: true))
        XCTAssertFalse(guardState.allowsQuit(pid: 2, time: 200, repeated: false))
        XCTAssertFalse(guardState.allowsQuit(pid: 2, time: 1_000_000_201, repeated: false))
        XCTAssertTrue(guardState.allowsQuit(pid: 2, time: 2_000_000_201, repeated: false))
        XCTAssertFalse(guardState.allowsQuit(pid: 2, time: 2_000_000_202, repeated: false))
    }

    func testErrorLogRetainsRecentEntriesWithoutPrivateDescriptions() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "errors.log")
        var data = Data(repeating: 65, count: ErrorLog.limit)
        data.append(Data("\nrecent\n".utf8))
        try data.write(to: url)
        let error = NSError(
            domain: "example", code: 42, userInfo: [NSLocalizedDescriptionKey: "secret"])
        ErrorLog.record("Save", error, directory: directory)
        let log = try String(contentsOf: url, encoding: .utf8)
        XCTAssertLessThanOrEqual(log.utf8.count, ErrorLog.limit)
        XCTAssertTrue(log.hasPrefix("recent\n"))
        XCTAssertTrue(log.contains("MacBeyond | Save | NSError (42)"))
        XCTAssertFalse(log.contains("secret"))
    }
}

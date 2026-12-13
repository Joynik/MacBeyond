import XCTest

final class CloudFolderTests: XCTestCase {
    func testChecksActualDriveFoldersAcrossAccounts() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let storage = home.appending(path: "Library/CloudStorage")
        for name in ["GoogleDrive-a/Мой диск", "GoogleDrive-b/My Drive", "Other/Drive"] {
            try FileManager.default.createDirectory(
                at: storage.appending(path: name), withIntermediateDirectories: true)
        }
        let folders = CloudFolder.discover(home: home)
        XCTAssertEqual(folders.compactMap(\.account), ["a", "b"])
        let expected = ["com~apple~CloudDocs", "Мой диск", "My Drive"]
        XCTAssertEqual(folders.map { $0.url.lastPathComponent }, expected)
        guard folders.count == 3 else { return }
        XCTAssertEqual(CloudFolder.status(for: folders[0].url, requireWrite: true), .unavailable)
        let drive = folders[1].url
        XCTAssertEqual(CloudFolder.status(for: drive, requireWrite: true), .granted)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: drive.path)
        XCTAssertEqual(CloudFolder.status(for: drive, requireWrite: true), .readOnly)
        XCTAssertEqual(CloudFolder.status(for: drive, requireWrite: false), .granted)
    }
}

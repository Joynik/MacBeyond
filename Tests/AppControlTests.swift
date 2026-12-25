import ApplicationServices
import XCTest

final class AppControlTests: XCTestCase {
    func testPermissionPaneNamesMatchSystemSettings() throws {
        let resources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Resources")
        let titles =
            [("en", "System & App Protection Override")]
            + [("ru", "Обход защиты системы и приложений")]
            + [("uk", "Обхід захисту системи та програм")]
        for (locale, title) in titles {
            let path = resources.appending(path: "\(locale).lproj/Localizable.strings")
            let values =
                try PropertyListSerialization.propertyList(
                    from: Data(contentsOf: path), format: nil) as? [String: String]
            XCTAssertEqual(values?["Accessibility"], title)
        }
    }
}

extension AppControlTests {
    func testFinderOnlyGrantDoesNotEnableGlobalControl() throws {
        guard #available(macOS 27.3, *) else { return }
        let key = kAXTrustedCheckOptionTargetBundleIdentifier as String
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        func check(_ options: CFDictionary) -> Bool {
            let request = options as NSDictionary
            XCTAssertNil(request[prompt])
            return request[key] as? String == "com.apple.finder"
        }
        XCTAssertTrue(AppControl.allowed(for: "com.apple.finder", check: check))
        XCTAssertFalse(AppControl.allowed(check: check))
    }

    func testExplicitGlobalRequestTargetsAllApps() {
        let granted = AppControl.allowed(prompt: true) { options in
            let request = options as NSDictionary
            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            XCTAssertEqual(request[prompt] as? Bool, true)
            if #available(macOS 27.3, *) {
                let key = kAXTrustedCheckOptionTargetBundleIdentifier as String
                XCTAssertEqual(
                    request[key] as? String, kAXTrustedCheckTargetAllApplications as String)
            }
            return false
        }
        XCTAssertFalse(granted)
    }
}

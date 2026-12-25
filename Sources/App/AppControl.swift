import AppKit
import ApplicationServices

enum AppControl {
    static let settings =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"

    // macOS 27.3 can grant access to one app without granting global control.
    static func allowed(
        for bundleID: String? = nil, prompt: Bool = false,
        check: (CFDictionary) -> Bool = { AXIsProcessTrustedWithOptions($0) }
    ) -> Bool {
        var options: [String: Any] = [:]
        if #available(macOS 27.3, *) {
            let key = kAXTrustedCheckOptionTargetBundleIdentifier as String
            options[key] = bundleID ?? (kAXTrustedCheckTargetAllApplications as String)
        }
        if prompt { options[kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String] = true }
        return check(options as CFDictionary)
    }

    static var finder: Bool { allowed(for: "com.apple.finder") }
}

import AppKit
import ObjectiveC

@MainActor
enum DisplayControls {
    static func state(_ action: QuickAction) -> Bool? {
        guard supported else { return nil }
        switch action {
        case .trueTone: return trueToneClient().flatMap { boolProperty("enabled", on: $0) }
        case .grayscale: return grayscaleState()
        case .nightShift: return nightShiftClient().flatMap { nightShiftState(on: $0) }
        default: return nil
        }
    }

    static func toggle(_ action: QuickAction) throws {
        guard supported else { throw QuickActionError.unavailable }
        switch action {
        case .trueTone: try toggleTrueTone()
        case .grayscale: try toggleGrayscale()
        case .nightShift:
            guard let client = nightShiftClient(), let current = nightShiftState(on: client)
            else { throw QuickActionError.unavailable }
            try setDisplayClientEnabled(!current, on: client)
        default: throw QuickActionError.unavailable
        }
    }

    // Revalidate private selectors and status layout before enabling another macOS release.
    private static let supported = ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27
    private static let brightness = dlopen(
        "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)

    private static let graphics = dlopen(
        "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY)
    private static let grayscaleGetter = graphics.flatMap { dlsym($0, "CGDisplayUsesForceToGray") }
    private static let grayscaleSetter = graphics.flatMap { dlsym($0, "CGDisplayForceToGray") }

    private static func grayscaleState() -> Bool? {
        guard let grayscaleGetter, grayscaleSetter != nil else { return nil }
        return unsafeBitCast(grayscaleGetter, to: (@convention(c) () -> Bool).self)()
    }

    private static func toggleGrayscale() throws {
        guard let current = grayscaleState(), let grayscaleSetter
        else { throw QuickActionError.unavailable }
        unsafeBitCast(grayscaleSetter, to: (@convention(c) (Bool) -> Void).self)(!current)
        guard grayscaleState() == !current else { throw QuickActionError.failed }
    }

    private static func nightShiftClient() -> NSObject? {
        guard brightness != nil, let type = NSClassFromString("CBBlueLightClient") as? NSObject.Type
        else { return nil }
        return type.init()
    }

    private static func implementation(
        _ client: NSObject, _ selector: Selector, encoding: String
    ) -> IMP? {
        guard let method = class_getInstanceMethod(type(of: client), selector),
            let actual = method_getTypeEncoding(method), String(cString: actual) == encoding
        else { return nil }
        return method_getImplementation(method)
    }

    private static func nightShiftState(on client: NSObject) -> Bool? {
        let selector = NSSelectorFromString("getBlueLightStatus:")
        guard
            let method = implementation(
                client, selector, encoding: "B24@0:8^{?=BBBi{?={?=ii}{?=ii}}QB}16")
        else { return nil }
        let get = unsafeBitCast(
            method, to: (@convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> Bool).self
        )
        // CoreBrightness StatusData on arm64 stores enabled at byte 1 and available at byte 32.
        return withUnsafeTemporaryAllocation(byteCount: 40, alignment: 8) { status in
            status.initializeMemory(as: UInt8.self, repeating: 0)
            guard let buffer = status.baseAddress, get(client, selector, buffer), status[32] != 0
            else { return nil }
            return status[1] != 0
        }
    }

    private static func trueToneClient() -> NSObject? {
        guard brightness != nil, let type = NSClassFromString("CBTrueToneClient") as? NSObject.Type
        else { return nil }
        let client = type.init()
        guard boolProperty("supported", on: client) == true,
            boolProperty("available", on: client) == true
        else { return nil }
        return client
    }

    private static func boolProperty(_ name: String, on client: NSObject) -> Bool? {
        let selector = NSSelectorFromString(name)
        guard let method = implementation(client, selector, encoding: "B16@0:8") else {
            return nil
        }
        return unsafeBitCast(method, to: (@convention(c) (AnyObject, Selector) -> Bool).self)(
            client, selector)
    }

    private static func toggleTrueTone() throws {
        guard let client = trueToneClient(), let current = boolProperty("enabled", on: client)
        else { throw QuickActionError.unavailable }
        try setDisplayClientEnabled(!current, on: client)
    }

    private static func setDisplayClientEnabled(_ enabled: Bool, on client: NSObject) throws {
        let selector = NSSelectorFromString("setEnabled:")
        guard let method = implementation(client, selector, encoding: "B20@0:8B16")
        else { throw QuickActionError.unavailable }
        let set = unsafeBitCast(
            method, to: (@convention(c) (AnyObject, Selector, Bool) -> Bool).self)
        guard set(client, selector, enabled) else { throw QuickActionError.failed }
    }
}

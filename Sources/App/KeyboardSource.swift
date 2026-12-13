import AppKit
import Carbon.HIToolbox

struct KeyboardSource: Identifiable {
    let source: TISInputSource

    var id: String { property(kTISPropertyInputSourceID) }
    var name: String { property(kTISPropertyLocalizedName) }

    var languageCode: String? {
        guard let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages),
            let languages = Unmanaged<CFArray>.fromOpaque(value).takeUnretainedValue() as? [String],
            let language = languages.first, language != "und"
        else { return nil }
        return language.split(separator: "-").first?.uppercased()
    }

    static var currentID: String? {
        TISCopyCurrentKeyboardInputSource().map { Self(source: $0.takeRetainedValue()).id }
    }

    private func property(_ key: CFString) -> String {
        guard let value = TISGetInputSourceProperty(source, key) else { return "" }
        return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
    }

    static func enabled() -> [Self] {
        let category = kTISPropertyInputSourceCategory as String
        let selectable = kTISPropertyInputSourceIsSelectCapable as String
        let enabled = kTISPropertyInputSourceIsEnabled as String
        guard let keyboard = kTISCategoryKeyboardInputSource else { return [] }
        let yes = true
        let filter = [category: keyboard, selectable: yes, enabled: yes] as CFDictionary
        guard let values = TISCreateInputSourceList(filter, false)?.takeRetainedValue(),
            let sources = values as? [TISInputSource]
        else { return [] }
        return sources.map(Self.init).filter { !$0.id.isEmpty }
    }
}

extension KeyboardSource {
    static func layouts() -> [Self] {
        var filter: [String: Any] = [:]
        filter[kTISPropertyInputSourceType as String] = kTISTypeKeyboardLayout as String
        filter[kTISPropertyInputSourceIsSelectCapable as String] = true
        filter[kTISPropertyInputSourceIsEnableCapable as String] = true
        guard
            let list = TISCreateInputSourceList(filter as CFDictionary, true)?.takeRetainedValue()
                as? [TISInputSource]
        else { return [] }
        return list.map(Self.init).filter { !$0.id.isEmpty && !$0.name.isEmpty }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

@MainActor
@Observable
final class ExtraLayouts {
    let layouts = KeyboardSource.layouts()
    private var previous: [String: String] = [:]
    private(set) var busy = false

    func change(_ id: String, enabled: Bool, activate: Bool) async throws {
        guard !busy else { throw CocoaError(.userCancelled) }
        busy = true
        defer { busy = false }
        let current = KeyboardSource.currentID
        let sources = KeyboardSource.enabled()
        let existing = sources.first { $0.id == id }
        guard (existing != nil) != enabled else { return }
        if let existing {
            if current == id {
                let others = sources.filter { $0.id != id }
                guard let fallback = others.first(where: { $0.id == previous[id] }) ?? others.first
                else { throw CocoaError(.featureUnsupported) }
                try await select(fallback)
            }
            guard KeyboardSource.currentID != id else { throw CocoaError(.featureUnsupported) }
            try check(TISDisableInputSource(existing.source))
            try await confirm { !KeyboardSource.enabled().contains { $0.id == id } }
            previous[id] = nil
        } else {
            guard let layout = KeyboardSource.layouts().first(where: { $0.id == id })
            else { throw CocoaError(.featureUnsupported) }
            try check(TISEnableInputSource(layout.source))
            try await confirm { KeyboardSource.enabled().contains { $0.id == id } }
            previous[id] = current
            if activate, let added = KeyboardSource.enabled().first(where: { $0.id == id }) {
                try await select(added)
            }
        }
    }

    private func select(_ layout: KeyboardSource) async throws {
        try check(TISSelectInputSource(layout.source))
        try await confirm { KeyboardSource.currentID == layout.id }
    }

    private func check(_ status: OSStatus) throws {
        if status != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    private func confirm(_ condition: () -> Bool) async throws {
        for _ in 0..<40 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        if !condition() { throw CocoaError(.featureUnsupported) }
    }
}

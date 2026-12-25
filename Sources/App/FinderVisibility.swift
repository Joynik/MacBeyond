import SwiftUI

typealias EditPreferences = ((inout Preferences) -> Void) -> Bool

struct FinderVisibility: View {
    let preferences: Preferences
    let change: EditPreferences
    @State private var failed = false
    private var options: FinderOptions { preferences.finderOptions }

    var body: some View {
        Section("File and Folder Actions") {
            HStack {
                Spacer()
                Text("Finder").frame(width: 78)
                Text("Services").frame(width: 78)
            }.font(.caption.weight(.medium))
            ForEach(preferences.menuActions, id: \.self) { action in
                let service = FinderService(rawValue: action.rawValue)?.rawValue
                let title = action == .tools ? "Tools — Hidden Files" : action.title
                row(
                    title,
                    finder: Binding(
                        get: { preferences.shows(action) },
                        set: { value in
                            _ = change { $0.setVisible(value, action: action) }
                        }), service: service)
                if action == .cut { row("Paste Cut Item", finder: nil, service: "paste") }
                if action == .symbolicLink {
                    row("Paste Symbolic Link", finder: nil, service: "pasteSymbolicLink")
                }
                if action == .pathAs || action == .hashes {
                    let formats = action == .pathAs ? FileFormat.paths : FileFormat.hashes
                    ForEach(formats, id: \.self) { format in
                        row(
                            format.title, finder: binding(format),
                            service: format == .full ? nil : format.rawValue, nested: true)
                    }
                }
            }
            Text(
                "Services also appear in cloud folders. A dash means this location is unavailable."
            )
            .font(.caption).foregroundStyle(.secondary)
            if failed { SettingsError(message: String(localized: "Could Not Update Services")) }
        }
    }

    private func binding(_ format: FileFormat) -> Binding<Bool> {
        Binding(
            get: { preferences.includesFormat(format) },
            set: { value in
                _ = change {
                    if format == .sha256 {
                        $0.setVisible(value, action: .copySHA256)
                        return
                    }
                    $0.finderOptions.formats.removeAll { $0 == format.rawValue }
                    if value {
                        $0.finderOptions.formats.append(format.rawValue)
                        if format.isPath { $0.setVisible(true, action: .pathAs) }
                    }
                }
            })
    }

    private func row(
        _ title: String, finder: Binding<Bool>?, service: String?, nested: Bool = false
    ) -> some View {
        HStack {
            Text(LocalizedStringKey(title)).padding(.leading, nested ? 20 : 0)
            Spacer()
            if let finder {
                Toggle("Finder", isOn: finder).labelsHidden().frame(width: 78)
            } else {
                Text("—").frame(width: 78)
            }
            if let service {
                Toggle(
                    "Services",
                    isOn: Binding(
                        get: { options.serviceEnabled(service) },
                        set: { value in
                            if change({ $0.finderOptions.serviceVisibility[service] = value }) {
                                failed = !ServiceVisibility.lastUpdateSucceeded
                            }
                        })
                ).labelsHidden().frame(width: 78)
            } else {
                Text("—").frame(width: 78)
            }
        }.toggleStyle(.checkbox)
    }
}

enum ServiceVisibility {
    @MainActor private(set) static var lastUpdateSucceeded = true

    @MainActor static func start(_ options: FinderOptions) -> Bool {
        lastUpdateSucceeded = apply(options)
        if !lastUpdateSucceeded {
            ErrorLog.record("Update Finder Services", CocoaError(.fileWriteUnknown))
        }
        return lastUpdateSucceeded
    }

    private static func apply(_ options: FinderOptions) -> Bool {
        guard let entries = Bundle.main.infoDictionary?["NSServices"] as? [[String: Any]],
            let bundle = Bundle.main.bundleIdentifier
        else { return false }
        let domain = "pbs" as CFString
        let key = "NSServicesStatus" as CFString
        CFPreferencesAppSynchronize(domain)
        var status = CFPreferencesCopyAppValue(key, domain) as? [String: Any] ?? [:]
        var changed = false
        for entry in entries {
            guard let id = entry["NSUserData"] as? String,
                let message = entry["NSMessage"] as? String,
                let menu = entry["NSMenuItem"] as? [String: String], let name = menu["default"]
            else { continue }
            let token = "\(bundle) - \(name) - \(message)"
            let enabled = options.serviceEnabled(id)
            var item = status[token] as? [String: Any] ?? [:]
            var modes = item["presentation_modes"] as? [String: Any] ?? [:]
            let context = modes["ContextMenu"] as? Bool ?? true
            let services = modes["ServicesMenu"] as? Bool ?? true
            let contextFlag = item["enabled_context_menu"] as? Bool ?? true
            let service = item["enabled_services_menu"] as? Bool ?? true
            if [context, services, contextFlag, service].allSatisfy({ $0 == enabled }) { continue }
            modes["ContextMenu"] = enabled
            modes["ServicesMenu"] = enabled
            item["presentation_modes"] = modes
            item["enabled_context_menu"] = enabled
            item["enabled_services_menu"] = enabled
            status[token] = item
            changed = true
        }
        guard changed else { return true }
        CFPreferencesSetAppValue(key, status as CFDictionary, domain)
        guard CFPreferencesAppSynchronize(domain) else { return false }
        NSUpdateDynamicServices()
        Task {
            do {
                try await SystemCommand.run("/System/Library/CoreServices/pbs", ["-update"])
            } catch { ErrorLog.record("Refresh Services", error) }
        }
        return true
    }
}

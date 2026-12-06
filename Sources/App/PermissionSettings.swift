import ApplicationServices
import FinderSync
import SwiftUI

@MainActor
@Observable
final class FolderAccess {
    enum Status {
        case checking, granted, denied, unavailable
    }

    private(set) var statuses: [URL: Status] = [:]
    private(set) var isChecking = false

    enum StandardFolder: CaseIterable {
        case desktop, documents, downloads

        var name: LocalizedStringKey {
            switch self {
            case .desktop: "Desktop"
            case .documents: "Documents"
            case .downloads: "Downloads"
            }
        }

        var url: URL {
            switch self {
            case .desktop: .desktopDirectory
            case .documents: .documentsDirectory
            case .downloads: .downloadsDirectory
            }
        }
    }

    func checkAll() {
        check(StandardFolder.allCases.map(\.url) + Self.externalVolumes())
    }

    static func externalVolumes() -> [URL] {
        let localKey = URLResourceKey.volumeIsLocalKey
        let keys: Set = [localKey, .volumeIsInternalKey, .volumeIsRemovableKey]
        let volumes =
            FileManager.default.mountedVolumeURLs(
                includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes
            ) ?? []
        return volumes.filter {
            guard let info = try? $0.resourceValues(forKeys: keys) else { return false }
            return info.volumeIsLocal == true
                && (info.volumeIsInternal == false || info.volumeIsRemovable == true)
        }
    }

    func check(_ folders: [URL]) {
        guard !isChecking else { return }
        isChecking = true
        statuses.removeAll()
        Task {
            for folder in folders {
                statuses[folder] = .checking
                let status: Status = await Task.detached {
                    do {
                        _ = try FileManager.default.contentsOfDirectory(atPath: folder.path)
                        return .granted
                    } catch let error as CocoaError where error.code == .fileReadNoPermission {
                        return .denied
                    } catch {
                        return .unavailable
                    }
                }.value
                statuses[folder] = status
            }
            isChecking = false
        }
    }

    func remove(_ folder: URL) {
        statuses.removeValue(forKey: folder)
    }
}

struct PermissionSettings: View {
    let folderAccess: FolderAccess
    @State private var extensionEnabled = false
    @State private var accessibilityEnabled = false
    @State private var externalVolumes: [URL] = []

    var body: some View {
        Form {
            Section("Finder Extension") {
                LabeledContent("Status") {
                    SettingsStatus(
                        title: extensionEnabled ? "Enabled" : "Disabled",
                        isPositive: extensionEnabled)
                }
                if !extensionEnabled {
                    Button("Open Finder Extension Settings", systemImage: "arrow.up.right.square") {
                        FIFinderSyncController.showExtensionManagementInterface()
                    }
                }
            }
            Section("Accessibility") {
                LabeledContent("Status") {
                    SettingsStatus(
                        title: accessibilityEnabled ? "Granted" : "Not Granted",
                        isPositive: accessibilityEnabled
                    )
                }
                if !accessibilityEnabled {
                    Text("finder.rename.help")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Request Accessibility Access", systemImage: "hand.raised") {
                        let options = [
                            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
                        ]
                        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
                    }
                }
            }
            folderAccessSection
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        .onReceive(
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)
        ) { _ in
            refresh()
        }
        .onReceive(
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)
        ) { notification in
            if let volume = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL {
                folderAccess.remove(volume)
            }
            refresh()
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            refresh()
        }
    }

    private var folderAccessSection: some View {
        Section("Files and Folders") {
            Text("folder.access.help")
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(FolderAccess.StandardFolder.allCases, id: \.self) { folder in
                LabeledContent(folder.name) { folderStatus(for: folder.url) }
            }
            ForEach(externalVolumes, id: \.self) { volume in
                LabeledContent {
                    folderStatus(for: volume)
                } label: {
                    Text(volume.lastPathComponent)
                }
            }
            Button("Request Access to All Folders", systemImage: "folder.badge.plus") {
                folderAccess.checkAll()
            }
            .disabled(folderAccess.isChecking)
        }
    }

    @ViewBuilder
    private func folderStatus(for folder: URL) -> some View {
        switch folderAccess.statuses[folder] {
        case .checking:
            Label("Checking Access…", systemImage: "hourglass").foregroundStyle(.secondary)
        case .granted:
            SettingsStatus(title: "Granted", isPositive: true)
        case .denied:
            SettingsStatus(title: "Not Granted", isPositive: false)
        case .unavailable:
            SettingsStatus(title: "Could Not Check Access", isPositive: false)
        case nil:
            Label("Not Checked", systemImage: "questionmark.circle").foregroundStyle(.secondary)
        }
    }

    private func refresh() {
        extensionEnabled = FIFinderSyncController.isExtensionEnabled
        accessibilityEnabled = AXIsProcessTrusted()
        externalVolumes = FolderAccess.externalVolumes()
    }
}

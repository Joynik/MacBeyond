import ApplicationServices
import Darwin
import FinderSync
import SwiftUI

@MainActor
@Observable
final class FolderAccess {
    private(set) var statuses: [URL: CloudFolder.Status] = [:]
    private(set) var clouds: [CloudFolder] = []
    private var pending = Set<URL>()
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
        refreshClouds()
    }

    private var discovery: Task<Void, Never>?

    func refreshClouds() {
        discovery?.cancel()
        discovery = Task {
            let found = await Task.detached { CloudFolder.discover() }.value
            guard !Task.isCancelled else { return }
            clouds = found
            check(found.map(\.url))
        }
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
        pending.formUnion(folders)
        guard !isChecking else { return }
        isChecking = true
        Task {
            while let folder = pending.popFirst() {
                statuses[folder] = .checking
                let cloud = clouds.contains { $0.url == folder }
                statuses[folder] = await Task.detached {
                    CloudFolder.status(for: folder, requireWrite: cloud)
                }.value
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
    @State private var finderEnabled = false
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
                LabeledContent("Control Your Entire Mac and All Apps") {
                    SettingsStatus(
                        title: accessibilityEnabled ? "Granted" : "Not Granted",
                        isPositive: accessibilityEnabled)
                }
                LabeledContent("Finder") {
                    SettingsStatus(
                        title: finderEnabled ? "Granted" : "Not Granted",
                        isPositive: finderEnabled)
                }
                if !accessibilityEnabled {
                    Text("finder.rename.help").font(.caption).foregroundStyle(.secondary)
                }
                AppControlButton()
                if #available(macOS 27.3, *), !finderEnabled {
                    Button("Request Finder Control") {
                        AppControl.openSettings(for: "com.apple.finder")
                    }
                }
            }
            folderAccessSection
            cloudSection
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

    private var cloudSection: some View {
        Section("Cloud Folders") {
            ForEach(folderAccess.clouds) { folder in
                HStack {
                    VStack(alignment: .leading) {
                        if let account = folder.account {
                            Text("Google Drive")
                            Text(verbatim: account + " · " + folder.url.lastPathComponent)
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("iCloud Drive")
                        }
                    }
                    Spacer()
                    folderStatus(for: folder.url)
                    Button {
                        requestAccess(folder.url)
                    } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                    .help("Request Folder Access")
                    .accessibilityLabel("Request Folder Access")
                }
                .help(folder.url.path)
            }
            if !folderAccess.clouds.contains(where: { $0.account != nil }) {
                LabeledContent("Google Drive") {
                    SettingsStatus(title: "Not Detected", isPositive: false)
                }
            }
            Button("Check Cloud Access", systemImage: "arrow.clockwise") {
                folderAccess.refreshClouds()
            }.disabled(folderAccess.isChecking)
        }
    }

    private func requestAccess(_ folder: URL) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.directoryURL = folder
        panel.begin { response in
            guard response == .OK else { return }
            folderAccess.refreshClouds()
        }
    }

    @ViewBuilder
    private func folderStatus(for folder: URL) -> some View {
        switch folderAccess.statuses[folder] {
        case .checking:
            Label("Checking Access…", systemImage: "hourglass").foregroundStyle(.secondary)
        case .granted:
            SettingsStatus(title: "Granted", isPositive: true)
        case .readOnly:
            SettingsStatus(title: "Read Only", isPositive: false)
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
        accessibilityEnabled = AppControl.allowed()
        finderEnabled = AppControl.finder
        externalVolumes = FolderAccess.externalVolumes()
        folderAccess.refreshClouds()
    }
}

struct AppControlButton: View {
    var body: some View {
        Button("Request Accessibility Access", systemImage: "arrow.up.right.square") {
            AppControl.openSettings()
        }
    }
}

extension AppControl {
    @MainActor
    static func openSettings(for bundleID: String? = nil) {
        if !allowed(for: bundleID) { _ = allowed(for: bundleID, prompt: true) }
        guard let url = URL(string: settings), NSWorkspace.shared.open(url) else {
            ErrorPresenter.show(CocoaError(.fileNoSuchFile), title: "Cannot Open Privacy Settings")
            return
        }
    }
}

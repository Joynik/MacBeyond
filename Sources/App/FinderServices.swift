import AppKit

@MainActor
final class FinderServices: NSObject {
    private let items: FinderItemActions

    init(items: FinderItemActions) {
        self.items = items
    }

    @objc(performFinderService:userData:error:)
    func performFinderService(
        _ input: NSPasteboard, userData: String?,
        error message: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        guard let userData, Preferences.load().finderOptions.serviceEnabled(userData),
            let urls = input.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
            !urls.isEmpty
        else {
            message.pointee =
                (Preferences.load().language ?? .system).text("Could Not Perform Finder Action")
                as NSString
            return
        }
        let revision = NSPasteboard.general.changeCount
        Task {
            do {
                if let format = FileFormat(rawValue: userData) {
                    try await items.copy(format, urls: urls, revision: revision)
                } else if let service = FinderService(rawValue: userData) {
                    try await perform(service, urls: urls, revision: revision)
                } else {
                    throw CocoaError(.featureUnsupported)
                }
            } catch {
                ErrorLog.record(userData, error)
                let alert = NSAlert(error: error)
                alert.messageText = (Preferences.load().language ?? .system).text(
                    "Could Not Perform Finder Action")
                NSApp.activate()
                alert.runModal()
            }
        }
    }

    private func perform(_ service: FinderService, urls: [URL], revision: Int) async throws {
        let preferences = Preferences.load()
        switch service {
        case .terminal:
            guard urls.count == 1 else { throw CocoaError(.fileReadUnsupportedScheme) }
            try await TerminalLauncher.open(urls[0], in: preferences.terminal ?? .warp)
        case .invertSelection:
            try await items.perform(.invertSelection, urls: [urls[0].deletingLastPathComponent()])
        case .paste, .pasteSymbolicLink:
            guard NSPasteboard.general.changeCount == revision else {
                throw CocoaError(.fileReadUnknown)
            }
            try await items.perform(
                service == .paste ? .paste : .pasteSymbolicLink,
                urls: [try service.destination(urls)])
        default:
            try await performOnItems(service, urls: urls, revision: revision)
        }
    }

    private func performOnItems(_ service: FinderService, urls: [URL], revision: Int) async throws {
        switch service {
        case .cut: try await items.perform(.cut, urls: urls)
        case .symbolicLink: try await items.perform(.copySymbolicLink, urls: urls)
        case .moveTo: try await items.perform(.moveTo, urls: urls)
        case .copyTo: try await items.perform(.copyTo, urls: urls)
        default:
            let result = try await Task.detached(priority: .userInitiated) {
                try Self.output(service, urls: urls)
            }.value
            try FinderClipboardItem.copyText(result, ifUnchanged: revision)
        }
    }

    nonisolated static func output(_ action: FinderService, urls: [URL]) throws -> String {
        switch action {
        case .copyPath:
            return urls.map(\.path).joined(separator: "\n")
        case .copyName, .copyFullName:
            return try FinderFileTransfer.names(urls, full: action == .copyFullName)
        case .copySHA256:
            return try urls.map(FinderFileTransfer.sha256).joined(separator: "\n")
        default:
            throw CocoaError(.fileReadUnsupportedScheme)
        }
    }
}

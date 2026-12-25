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
        guard let preferences = try? Preferences.read() else {
            message.pointee = String(localized: "Could Not Load Settings") as NSString
            return
        }
        guard let userData, preferences.finderOptions.serviceEnabled(userData),
            let urls = input.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
            !urls.isEmpty
        else {
            message.pointee =
                (preferences.language ?? .system).text("Could Not Perform Finder Action")
                as NSString
            return
        }
        let revision = NSPasteboard.general.changeCount
        Task {
            do {
                if let format = FileFormat(rawValue: userData) {
                    try await items.copy(format, urls: urls, revision: revision)
                } else if let service = FinderService(rawValue: userData) {
                    try await perform(
                        service, urls: urls, revision: revision, preferences: preferences)
                } else {
                    throw CocoaError(.featureUnsupported)
                }
            } catch {
                ErrorPresenter.show(
                    error, title: "Could Not Perform Finder Action", context: userData)
            }
        }
    }

    private func perform(
        _ service: FinderService, urls: [URL], revision: Int, preferences: Preferences
    ) async throws {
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
                urls: [try service.destination(urls)], revision: revision)
        case .cut, .symbolicLink, .moveTo, .copyTo, .copyName, .copyFullName, .copySHA256:
            guard let action = FinderMenuAction(rawValue: service.rawValue),
                let command = FinderItemCommand.forSelection(action)
            else { throw CocoaError(.featureUnsupported) }
            try await items.perform(command, urls: urls, revision: revision)
        case .copyPath: try await items.copy(.full, urls: urls, revision: revision)
        }
    }
}

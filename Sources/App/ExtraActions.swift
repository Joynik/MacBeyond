import AppKit
import Carbon.HIToolbox

extension FinderItemActions {
    func performExtra(_ request: FinderRequest, preferences: Preferences) async throws {
        guard request.targets.allSatisfy(\.isFileURL) else { return }
        let options = preferences.finderOptions
        if let format = request.format {
            guard preferences.includesFormat(format),
                preferences.shows(format.isPath ? .pathAs : .hashes)
            else { return }
            try await copy(
                format, urls: request.targets,
                revision: request.clipboardRevision ?? board.changeCount)
        } else if let id = request.applicationID {
            guard preferences.shows(.openWith),
                options.applications.contains(where: { $0.id == id && $0.enabled }),
                let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            else { throw CocoaError(.fileNoSuchFile) }
            _ = try await NSWorkspace.shared.open(
                request.targets, withApplicationAt: app, configuration: .init())
        } else if request.toggleHidden == true && preferences.shows(.tools) {
            guard AXIsProcessTrusted(), let finder = NSWorkspace.shared.frontmostApplication,
                finder.bundleIdentifier == "com.apple.finder"
            else { throw CocoaError(.featureUnsupported) }
            for down in [true, false] {
                guard
                    let event = CGEvent(
                        keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_Period),
                        keyDown: down)
                else { throw CocoaError(.featureUnsupported) }
                event.flags = [.maskShift, .maskCommand]
                if down { HiddenFilesState.willToggle(in: finder) }
                event.postToPid(finder.processIdentifier)
            }
        }
    }

    func copy(_ format: FileFormat, urls: [URL], revision: Int) async throws {
        let result = try await operations.run(
            format.title, total: urls.count, streaming: true
        ) { counter in
            try FinderFileTransfer.output(format, urls: urls, counter: &counter)
        }
        if !format.isPath && board.changeCount != revision {
            operations.offer(result, format: format)
            return
        }
        try FinderClipboardItem.copyText(result, ifUnchanged: revision, to: board)
    }
}

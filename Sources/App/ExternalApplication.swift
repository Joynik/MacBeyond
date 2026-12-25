import AppKit

@MainActor
final class ExternalApplication {
    static let shared = ExternalApplication()
    private var previous: NSRunningApplication?

    private init() {
        let workspace = NSWorkspace.shared
        remember(workspace.frontmostApplication)
        workspace.notificationCenter.addObserver(
            self, selector: #selector(activated),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    var current: NSRunningApplication? {
        let front = NSWorkspace.shared.frontmostApplication
        let target = front?.processIdentifier == getpid() ? previous : front
        guard let target, !target.isTerminated else { return nil }
        return target
    }

    @objc private func activated(_ note: Notification) {
        remember(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
    }

    private func remember(_ app: NSRunningApplication?) {
        if let app, app.processIdentifier != getpid() { previous = app }
    }
}

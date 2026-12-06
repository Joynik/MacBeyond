import SwiftUI

struct SettingsWindowChrome<Header: View>: NSViewRepresentable {
    @ViewBuilder let header: () -> Header

    func makeNSView(context: Context) -> SettingsWindowObserver {
        SettingsWindowObserver(header: NSHostingView(rootView: header()))
    }

    func updateNSView(_ view: SettingsWindowObserver, context: Context) {
        guard let host = view.headerItem.view as? NSHostingView<Header> else { return }
        host.rootView = header()
        host.frame.size.width = host.fittingSize.width
    }
}

final class SettingsWindowObserver: NSView, NSToolbarDelegate {
    private static weak var settingsWindow: NSWindow?
    let headerItem = NSToolbarItem(itemIdentifier: .init("MacBeyondSettingsHeader"))

    init(header: NSView) {
        super.init(frame: .zero)
        header.frame.size = header.fittingSize
        headerItem.view = header
        headerItem.label = "MacBeyond Settings"
        headerItem.isBordered = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(header:)")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self)
        guard let window else { return }
        Self.settingsWindow = window
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = false
        window.titlebarSeparatorStyle = .line
        let toolbar = NSToolbar(identifier: "MacBeyondSettings")
        toolbar.delegate = self
        window.toolbar = toolbar
        window.toolbarStyle = .unifiedCompact
        window.styleMask.remove(.fullSizeContentView)
        center.addObserver(
            self, selector: #selector(windowOpened(_:)), name: NSWindow.didBecomeKeyNotification,
            object: window)
        center.addObserver(
            self, selector: #selector(windowClosed(_:)), name: NSWindow.willCloseNotification,
            object: window)
        if window.isVisible {
            NSApp.setActivationPolicy(.regular)
        }
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [headerItem.itemIdentifier]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [headerItem.itemIdentifier]
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        identifier == headerItem.itemIdentifier ? headerItem : nil
    }

    static func reveal() {
        guard let window = settingsWindow else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func windowOpened(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }

    @objc private func windowClosed(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

import AppKit

@MainActor
final class LanguageBadge {
    private let label = NSTextField(labelWithString: "")
    private lazy var panel: NSPanel = {
        let window = NSPanel(
            contentRect: NSRect(
                origin: .zero, size: Self.badgeSize),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        let view = NSView(frame: window.frame)
        view.wantsLayer = true
        view.layer?.borderWidth = 1
        view.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        label.textColor = NSColor(calibratedWhite: 0.96, alpha: 1)
        label.alignment = .center
        view.addSubview(label)
        window.contentView = view
        return window
    }()

    private static let textShadow: NSShadow = {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.65)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        return shadow
    }()

    nonisolated static let badgeSize = CGSize(width: 72, height: 52)

    nonisolated static func centeredFrame(on screen: CGRect, scale: Double = 1) -> CGRect {
        let badgeSize = CGSize(
            width: (Self.badgeSize.width * scale).rounded(),
            height: (Self.badgeSize.height * scale).rounded())
        return CGRect(
            x: screen.midX - badgeSize.width / 2, y: screen.midY - badgeSize.height / 2,
            width: badgeSize.width, height: badgeSize.height)
    }

    func showCentered(_ code: String, pid: pid_t?, opacity: Double, scale: Double) -> Bool {
        guard let screen = activeScreen(pid) else { return false }
        let frame = Self.centeredFrame(on: screen.frame, scale: scale)
        panel.alphaValue = 1
        panel.contentView?.layer?.backgroundColor =
            NSColor(calibratedWhite: 0.14, alpha: opacity).cgColor
        panel.contentView?.layer?.cornerRadius = 14 * scale
        label.font = .systemFont(ofSize: 23 * scale, weight: .semibold)
        label.shadow = Self.textShadow
        label.stringValue = code
        let height = label.intrinsicContentSize.height
        label.frame = NSRect(
            x: 0, y: ((frame.height - height) / 2).rounded(),
            width: frame.width, height: height)
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        return panel.isVisible
    }

    private func activeScreen(_ pid: pid_t?) -> NSScreen? {
        let screens = NSScreen.screens
        guard screens.count > 1, let pid, let top = screens.first?.frame.maxY,
            let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return NSScreen.main ?? screens.first }
        for window in windows {
            guard window[kCGWindowOwnerPID as String] as? pid_t == pid,
                window[kCGWindowLayer as String] as? Int == 0,
                let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                var frame = CGRect(dictionaryRepresentation: bounds), !frame.isEmpty
            else { continue }
            frame.origin.y = top - frame.maxY
            if let index = Self.displayIndex(for: frame, screens: screens.map(\.frame)) {
                return screens[index]
            }
        }
        return screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    }

    nonisolated static func displayIndex(for frame: CGRect, screens: [CGRect]) -> Int? {
        let areas = screens.map { screen in
            let overlap = screen.intersection(frame)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        guard let largest = areas.max(), largest > 0 else { return nil }
        return areas.firstIndex(of: largest)
    }

    func fade() async {
        for step in 1...10 {
            try? await Task.sleep(for: .milliseconds(15))
            guard !Task.isCancelled else { return }
            panel.alphaValue = 1 - CGFloat(step) / 10
        }
        hide()
    }

    func hide() {
        panel.orderOut(nil)
    }
}

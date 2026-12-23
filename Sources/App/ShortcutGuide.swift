import ApplicationServices
import SwiftUI

@MainActor
final class ShortcutGuide {
    private var hold = ShortcutGuideHold()
    private var displayTask: Task<Void, Never>?
    private var panel: NSPanel?
    private var isPinned = false
    private var outsideClick: Any?
    private var localClick: Any?
    private var appActivation: NSObjectProtocol?
    private var activationTracker: NSObjectProtocol?
    private var mostRecentExternalApp: NSRunningApplication?

    func trackActiveApps() {
        guard activationTracker == nil else { return }
        let workspace = NSWorkspace.shared
        rememberExternalApp(workspace.frontmostApplication)
        activationTracker = workspace.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app =
                notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.rememberExternalApp(app) }
        }
    }

    private func rememberExternalApp(_ app: NSRunningApplication?) {
        if let app, app.processIdentifier != getpid() { mostRecentExternalApp = app }
    }

    func handle(_ type: CGEventType, event: CGEvent, settings: ShortcutGuidePreferences) {
        guard !isPinned else { return }
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
            .intersection(KeyboardSwitcher.shortcutModifiers)
        let action = action(
            type, code: code, flags: flags, deviceFlags: event.flags.rawValue, settings: settings)
        switch action {
        case .arm: schedule(settings)
        case .dismiss: hide()
        case .none: break
        }
    }

    func cancel() {
        _ = hold.cancel()
        hide()
    }

    private func action(
        _ type: CGEventType, code: Int, flags: NSEvent.ModifierFlags, deviceFlags: UInt64,
        settings: ShortcutGuidePreferences
    ) -> ShortcutGuideHold.Action {
        let required = NSEvent.ModifierFlags(rawValue: UInt(clamping: settings.modifiers ?? 0))
        switch type {
        case .flagsChanged:
            let modifier = GuideModifier.allCases.first { $0.left == code || $0.right == code }
            guard let modifier, modifier.isDown(code: code, deviceFlags: deviceFlags) else {
                return hold.release(code, requiredModifiersHeld: flags.contains(required))
            }
            let matches =
                settings.keyCode == nil && settings.accepts(code) && flags == modifier.flag
            return hold.press(code, matches: matches)
        case .keyDown:
            let matches = settings.keyCode == code && flags == required
            return hold.press(code, matches: matches)
        case .keyUp: return hold.release(code)
        default: return .none
        }
    }

    func openFromMenu() {
        cancel()
        guard AXIsProcessTrusted() else {
            let option = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([option: true] as CFDictionary)
            return
        }
        let frontmost = NSWorkspace.shared.frontmostApplication
        let target = frontmost?.processIdentifier == getpid() ? mostRecentExternalApp : frontmost
        guard let app = target ?? frontmost, !app.isTerminated else { return }
        isPinned = true
        observeDismissal(targetPID: app.processIdentifier)
        displayTask = Task { [weak self] in
            await self?.load(app)
        }
    }

    private func observeDismissal(targetPID: pid_t) {
        let mouseDown: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: mouseDown) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        }
        localClick = NSEvent.addLocalMonitorForEvents(matching: mouseDown) { [weak self] event in
            if event.window == nil || event.window != self?.panel { self?.cancel() }
            return event
        }
        appActivation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app =
                notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.processIdentifier != targetPID {
                MainActor.assumeIsolated { self?.cancel() }
            }
        }
    }

    private func schedule(_ settings: ShortcutGuidePreferences) {
        displayTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(settings.delay))
            } catch { return }
            guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication
            else { return }
            await self?.load(app, dismissal: settings.dismissalMode)
        }
    }

    private func load(
        _ app: NSRunningApplication, dismissal: ShortcutGuideDismissal = .focusLoss
    ) async {
        let pid = app.processIdentifier
        let reader = Task.detached(priority: .userInitiated) { MenuShortcuts.read(pid: pid) }
        let groups = await withTaskCancellationHandler {
            await reader.value
        } onCancel: {
            reader.cancel()
        }
        guard !Task.isCancelled else { return }
        guard
            isPinned
                || (NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
                    && hold.show())
        else { return }
        if dismissal == .focusLoss && !isPinned {
            isPinned = true
            observeDismissal(targetPID: pid)
        }
        show(app, groups: groups)
    }

    private func show(_ app: NSRunningApplication, groups: [MenuShortcutGroup]) {
        guard
            let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                ?? NSScreen.main
        else {
            cancel()
            return
        }
        let visible = screen.visibleFrame
        let rowCount = groups.reduce(0) { $0 + $1.shortcuts.count }
        let maxColumns = max(1, min(4, Int((visible.width - 24) / 290)))
        let columns = min(maxColumns, max(1, groups.count), max(1, (rowCount + 13) / 14))
        let sections = makeColumns(groups, count: columns)
        let longestColumn = sections.map { $0.reduce(0) { $0 + estimatedHeight($1) } }.max() ?? 124
        let width = min(visible.width - 40, max(360, CGFloat(columns * 290 + 24)))
        let height = min(visible.height * 0.86, max(190, CGFloat(longestColumn + 86)))
        let rect = NSRect(
            x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height)
        let panel = NSPanel(
            contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        let preferences = PreferencesStore.shared.current
        switch preferences.theme {
        case .light: panel.appearance = NSAppearance(named: .aqua)
        case .dark: panel.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        let view = ShortcutGuideView(
            appName: app.localizedName ?? "", icon: app.icon, columns: sections
        )
        .environment(\.locale, (preferences.language ?? .system).locale)
        panel.contentView = NSHostingView(rootView: view)
        self.panel = panel
        panel.orderFrontRegardless()
    }

    private func makeColumns(_ groups: [MenuShortcutGroup], count: Int) -> [[MenuShortcutGroup]] {
        var remaining = groups[...]
        var remainingHeight = groups.reduce(0) { $0 + estimatedHeight($1) }
        var columns: [[MenuShortcutGroup]] = []
        for columnsLeft in stride(from: count, to: 1, by: -1) {
            let target = remainingHeight / columnsLeft
            let limit = remaining.count - columnsLeft + 1
            var used = 0
            var size = 0
            for group in remaining.prefix(limit) {
                let height = estimatedHeight(group)
                if size > 0 && abs(used - target) <= abs(used + height - target) { break }
                size += 1
                used += height
            }
            columns.append(Array(remaining.prefix(size)))
            remaining = remaining.dropFirst(size)
            remainingHeight -= used
        }
        columns.append(Array(remaining))
        return columns
    }

    private func estimatedHeight(_ group: MenuShortcutGroup) -> Int {
        32
            + group.shortcuts.indices.reduce(0) { height, index in
                height + 21 + (startsSubmenu(in: group, at: index) ? 20 : 0)
            }
    }

    private func hide() {
        displayTask?.cancel()
        displayTask = nil
        panel?.orderOut(nil)
        panel = nil
        isPinned = false
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        if let localClick { NSEvent.removeMonitor(localClick) }
        if let appActivation { NSWorkspace.shared.notificationCenter.removeObserver(appActivation) }
        outsideClick = nil
        localClick = nil
        appActivation = nil
    }
}

extension GuideModifier {
    var flag: NSEvent.ModifierFlags {
        switch self {
        case .control: .control
        case .option: .option
        case .shift: .shift
        case .command: .command
        }
    }

    func isDown(code: Int, deviceFlags: UInt64) -> Bool {
        // The device-specific flags distinguish the left and right physical keys.
        let marks: (left: UInt64, right: UInt64)
        switch self {
        case .control: marks = (0x01, 0x2000)
        case .option: marks = (0x20, 0x40)
        case .shift: marks = (0x02, 0x04)
        case .command: marks = (0x08, 0x10)
        }
        return deviceFlags & (code == left ? marks.left : marks.right) != 0
    }
}

private func startsSubmenu(in group: MenuShortcutGroup, at index: Int) -> Bool {
    let path = group.shortcuts[index].path
    return !path.isEmpty && (index == 0 || path != group.shortcuts[index - 1].path)
}

private struct ShortcutGuideView: View {
    let appName: String
    let icon: NSImage?
    let columns: [[MenuShortcutGroup]]
    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if columns.allSatisfy(\.isEmpty) {
                ContentUnavailableView("No Menu Shortcuts Available", systemImage: "keyboard")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(columns.indices, id: \.self) { column in
                            VStack(alignment: .leading, spacing: 13) {
                                ForEach(columns[column].indices, id: \.self) { index in
                                    group(columns[column][index])
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    }
                    .padding(16)
                }
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18).strokeBorder(.separator.opacity(0.65))
                .allowsHitTesting(false)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            if let icon {
                Image(nsImage: icon).resizable().frame(width: 29, height: 29)
            }
            Text(appName)
                .font(.headline)
                .lineLimit(1)
            Spacer()
            Label("Keyboard Shortcuts", systemImage: "keyboard")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func group(_ group: MenuShortcutGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(group.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
            Divider().padding(.bottom, 4)
            ForEach(group.shortcuts.indices, id: \.self) { index in
                let shortcut = group.shortcuts[index]
                if let submenu = shortcut.path.last, startsSubmenu(in: group, at: index) {
                    Text(submenu)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 7)
                        .padding(.top, 6)
                }
                row(shortcut)
            }
        }
    }

    private func row(_ shortcut: MenuShortcut) -> some View {
        HStack(spacing: 8) {
            Text(shortcut.title)
                .fixedSize(horizontal: false, vertical: true)
                .help(shortcut.title)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: shortcut.symbols)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .fixedSize()
            Text(verbatim: shortcut.key)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .frame(minWidth: 23, alignment: .center)
                .fixedSize()
        }
        .font(.system(size: 12))
        .foregroundStyle(shortcut.enabled ? Color.primary : Color.secondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .frame(minHeight: 21)
    }
}

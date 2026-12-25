import Foundation

enum QuickAction: String, Identifiable {
    case restartFinder = "Restart Finder…"
    case restartDock = "Restart Dock…"
    case activityMonitor = "Open Activity Monitor"
    case shortcuts = "Show Keyboard Shortcuts"
    case darkMode = "Dark Mode"
    case trueTone = "True Tone"
    case grayscale = "Grayscale Mode"
    case nightShift = "Night Shift"
    case lowPower = "Low Power Mode"
    case awake = "Keep Awake"
    case corners = "Hot Corners"
    case functionKeys = "Use F1–F12 as Standard Function Keys"
    case muteSound = "Mute Sound"
    case muteMicrophone = "Mute Microphone"
    case sleepDisplay = "Sleep Display"
    case cat = "Clean Keyboard (Cat Mode)"
    case cleanDisplay = "Clean Displays"
    case emptyTrash = "Empty Trash…"
    case eject = "Eject External Disks…"
    case quitAll = "Quit All Apps"
    case quitOthers = "Quit Other Apps"
    case clearAll = "Clear All Notifications"
    case clearVisible = "Clear Visible Notifications"
    case hideAll = "Hide All Windows"
    case minimizeAll = "Minimize All Windows"
    case minimizeOthers = "Minimize Other Apps’ Windows"
    case restore = "Restore Minimized Windows"
    case minimizeActive = "Minimize Active App’s Windows"

    var id: String { rawValue }

    var isToggle: Bool {
        switch self {
        case .darkMode, .trueTone, .grayscale, .nightShift, .lowPower, .awake, .corners,
            .functionKeys, .muteSound, .muteMicrophone, .cat, .cleanDisplay:
            true
        default: false
        }
    }

    func menuTitle(active: Bool) -> String {
        switch self {
        case .darkMode: active ? "Switch to Light Mode" : "Switch to Dark Mode"
        case .muteSound: active ? "Unmute Sound" : rawValue
        case .muteMicrophone: active ? "Unmute Microphone" : rawValue
        default: rawValue
        }
    }

    func icon(active: Bool = false) -> String {
        switch self {
        case .darkMode: active ? "sun.max" : "moon"
        case .muteSound: active ? "speaker.wave.2" : "speaker.slash"
        case .muteMicrophone: active ? "mic" : "mic.slash"
        default: Self.icons[self, default: "bolt"]
        }
    }

    private static let icons: [Self: String] = [
        .restartFinder: "face.smiling",
        .restartDock: "dock.rectangle",
        .activityMonitor: "waveform.path.ecg",
        .shortcuts: "keyboard",
        .trueTone: "sun.horizon",
        .grayscale: "circle.lefthalf.filled",
        .nightShift: "moon.stars",
        .lowPower: "battery.25percent",
        .awake: "cup.and.saucer",
        .corners: "viewfinder",
        .functionKeys: "function",
        .sleepDisplay: "display",
        .cat: "keyboard.badge.ellipsis",
        .cleanDisplay: "sparkles",
        .emptyTrash: "trash",
        .eject: "eject",
        .quitAll: "power",
        .quitOthers: "power.circle",
        .clearAll: "bell.slash",
        .clearVisible: "bell.badge.slash",
        .hideAll: "eye.slash",
        .minimizeAll: "arrow.down.right.and.arrow.up.left",
        .minimizeOthers: "rectangle.on.rectangle.slash",
        .restore: "arrow.up.left.and.arrow.down.right",
        // swiftlint:disable:next trailing_comma
        .minimizeActive: "minus.rectangle",
    ]

    private static let windowActions: [Self] =
        [.hideAll, .minimizeAll, .minimizeOthers, .restore, .minimizeActive]

    static let groups: [(String, [Self])] =
        [("Keyboard", [.shortcuts, .functionKeys])]
        + [
            (
                "Display and Desktop",
                [.darkMode, .trueTone, .grayscale, .nightShift, .corners, .sleepDisplay]
            )
        ]
        + [("Power", [.lowPower, .awake]), ("Sound", [.muteSound, .muteMicrophone])]
        + [("Cleaning", [.cat, .cleanDisplay, .emptyTrash, .eject])]
        + [
            (
                "Applications",
                [.activityMonitor, .quitAll, .quitOthers, .restartFinder, .restartDock]
            )
        ]
        + [("Windows", windowActions)]
        + [("Notifications", [.clearAll, .clearVisible])]
}

enum QuickActionError: Error {
    case failed, accessibility, unavailable, busy
    var key: String {
        switch self {
        case .busy: "Action already in progress"
        case .failed: "Quick Action Failed"
        case .accessibility: "Quick Action Requires Accessibility"
        case .unavailable: "Quick Action Unavailable"
        }
    }
}

extension QuickAction {
    var resource: Self {
        switch self {
        case .clearVisible: .clearAll
        case .cleanDisplay: .cat
        case .restartDock: .corners
        case .restartFinder: .emptyTrash
        case .quitOthers, .minimizeOthers, .hideAll, .restore, .minimizeAll, .minimizeActive:
            .quitAll
        default: self
        }
    }
}

struct ActionAvailability {
    private var running = Set<QuickAction>()
    mutating func begin(_ action: QuickAction) -> Bool { running.insert(action.resource).inserted }
    mutating func end(_ action: QuickAction) { running.remove(action.resource) }
    func busy(_ action: QuickAction) -> Bool { running.contains(action.resource) }
}

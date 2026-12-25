import AppKit
import TOML

enum AppLanguage: String, Codable, CaseIterable {
    case system
    case english = "en"
    case russian = "ru"
    case ukrainian = "uk"

    var locale: Locale {
        self == .system ? .current : Locale(identifier: rawValue)
    }

    func text(_ key: String) -> String {
        let localizedBundle = Bundle.main.url(forResource: rawValue, withExtension: "lproj")
            .flatMap(Bundle.init(url:))
        return (localizedBundle ?? .main).localizedString(forKey: key, value: nil, table: nil)
    }
}

enum PresetIcon: String, Codable, CaseIterable, Identifiable {
    case file
    case text = "file-text"
    case json = "braces"
    case spreadsheet = "file-spreadsheet"
    case slides = "presentation"
    case folder = "folder-plus"
    case create = "file-plus"

    var id: Self { self }

    func title(in language: AppLanguage) -> String {
        switch self {
        case .file: language.text("File")
        case .text: language.text("Text")
        case .json: "JSON"
        case .spreadsheet: language.text("Spreadsheet")
        case .slides: language.text("Presentation")
        case .folder: language.text("Folder")
        case .create: language.text("Create")
        }
    }

    var image: NSImage? {
        guard let url = Bundle.main.url(forResource: rawValue, withExtension: "svg"),
            let image = NSImage(contentsOf: url)
        else { return nil }
        image.size = NSSize(width: 16, height: 16)
        image.isTemplate = true
        return image
    }
}

struct Preset: Codable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var fileExtension = ""
    var icon: PresetIcon = .file
    var enabled = true

    func title(in language: AppLanguage = .system) -> String {
        switch id {
        case "folder": language.text("Folder")
        case "empty": language.text("Empty File")
        case "txt": language.text("Text File")
        default: name
        }
    }

    func menuTitle(in language: AppLanguage) -> String {
        let title = title(in: language)
        return fileExtension.isEmpty ? title : "\(title) (.\(fileExtension))"
    }

    var isBuiltIn: Bool { UUID(uuidString: id) == nil }

    static let defaults: [Preset] = [
        .init(id: "folder", name: "", icon: .folder),
        .init(id: "empty", name: ""),
        .init(id: "txt", name: "", fileExtension: "txt", icon: .text),
        .init(id: "md", name: "Markdown", fileExtension: "md", icon: .text),
        .init(id: "json", name: "JSON", fileExtension: "json", icon: .json),
        .init(id: "docx", name: "Word", fileExtension: "docx", icon: .text, enabled: false),
        .init(id: "xlsx", name: "Excel", fileExtension: "xlsx", icon: .spreadsheet, enabled: false),
        .init(id: "pptx", name: "PowerPoint", fileExtension: "pptx", icon: .slides, enabled: false),
        .init(id: "pages", name: "Pages", fileExtension: "pages", icon: .text, enabled: false),
        .init(
            id: "numbers", name: "Numbers", fileExtension: "numbers", icon: .spreadsheet,
            // swiftlint:disable:next trailing_comma
            enabled: false),
    ]
}

enum FinderMenuAction: String, CaseIterable {
    case create
    case terminal
    case openWith, copyPath, pathAs, hashes, tools
    case copyName, copyFullName, cut, moveTo, copyTo, copySHA256, symbolicLink, invertSelection

    var title: String {
        switch self {
        case .create: "Create"
        case .terminal: "Open in Terminal"
        case .openWith: "Open In"
        case .pathAs: "Copy Path As"
        case .hashes: "Copy Hash"
        case .tools: "Tools"
        case .copyPath: "Copy Path"
        case .copyName: "Copy Name"
        case .copyFullName: "Copy Name with Extension"
        case .cut: "Cut"
        case .moveTo: "Move to…"
        case .copyTo: "Copy to…"
        case .copySHA256: "Copy SHA-256"
        case .symbolicLink: "Copy as Symbolic Link"
        case .invertSelection: "Invert Selection"
        }
    }

    var icon: String {
        switch self {
        case .create: "plus.square"
        case .terminal: "terminal"
        case .openWith: "app"
        case .pathAs: "link"
        case .hashes: "number"
        case .tools: "wrench.and.screwdriver"
        case .copyPath: "document.on.document"
        case .copyName, .copyFullName: "text.cursor"
        case .cut: "scissors"
        case .moveTo: "folder.badge.minus"
        case .copyTo: "folder.badge.plus"
        case .copySHA256: "number"
        case .symbolicLink: "link"
        case .invertSelection: "square.dashed.inset.filled"
        }
    }

    static let shortcutActions = allCases.filter {
        ![.create, .tools, .openWith, .hashes, .pathAs].contains($0)
    }

    var dragID: String { "menu:" + rawValue }
}

enum SettingsTheme: String, CaseIterable, Codable {
    case system, light, dark
}

struct QuickActionOrder: Codable {
    var groups: [String] = []
    var commands: [String: [String]] = [:]

    func withSeparateWindowGroups() -> Self {
        let legacy = "Applications and Windows"
        let replacement = ["Applications", "Windows"]
        var updated = self
        updated.groups = groups.flatMap { $0 == legacy ? replacement : [$0] }
        if let saved = updated.commands.removeValue(forKey: legacy) {
            for group in replacement where updated.commands[group] == nil {
                updated.commands[group] = saved
            }
        }
        return updated
    }

    static func ordered(_ defaults: [String], using saved: [String]) -> [String] {
        var remaining = Set(defaults)
        let known = saved.filter { remaining.remove($0) != nil }
        return known + defaults.filter { remaining.contains($0) }
    }

    static func moving(
        _ source: String, relativeTo target: String, after: Bool, in order: [String]
    ) -> [String] {
        order.moving(source, relativeTo: target, after: after, id: \.self)
    }
}

extension Array {
    func moving<ID: Equatable>(
        _ source: ID, relativeTo target: ID, after: Bool,
        id: KeyPath<Element, ID>
    ) -> Self {
        guard source != target, let index = firstIndex(where: { $0[keyPath: id] == source })
        else { return self }
        var updated = self
        let value = updated.remove(at: index)
        guard let destination = updated.firstIndex(where: { $0[keyPath: id] == target })
        else { return self }
        updated.insert(value, at: destination + (after ? 1 : 0))
        return updated
    }
}

struct CommandHotkey: Codable {
    let keyCode: Int
    let modifiers: Int
    let label: String

    func matches(keyCode: Int, modifiers: Int) -> Bool {
        self.keyCode == keyCode && self.modifiers == modifiers
    }

    func conflicts(with keyboard: KeyboardPreferences?, guide: ShortcutGuidePreferences?) -> Bool {
        if let keyboard, keyboard.enabled {
            if matches(keyCode: keyboard.keyCode, modifiers: keyboard.modifiers) { return true }
        }
        if let guide, guide.enabled, let code = guide.keyCode {
            return matches(keyCode: code, modifiers: guide.modifiers ?? 0)
        }
        return false
    }
}

struct Preferences: Codable {
    var creationEnabled = true
    var presets = Preset.defaults
    var language: AppLanguage?
    var terminal: FinderTerminal?
    var terminalEnabled: Bool?
    var copyPathEnabled: Bool?
    var menuOrder: [String]?
    var hiddenItemActions: [String]?
    var hiddenQuickActions: [String]?
    var quickActionOrder: QuickActionOrder?
    var commandHotkeys: [String: CommandHotkey]?
    var theme: SettingsTheme?
    var liquidGlass: Bool?
    var finderFeatures: FinderOptions?
    var typing: TypingOptions?
    var pasteAsFile: Bool?
    var maximizeGreenButton: Bool?
    var protectQuit: Bool?
    var keyboard: KeyboardPreferences?
    var shortcutGuide: ShortcutGuidePreferences?

    func hasShortcutConflict() -> Bool {
        if extraConflict { return true }
        if protectQuit == true && quitConflict { return true }
        if commandHotkeys?.values.contains(where: {
            $0.conflicts(with: keyboard, guide: shortcutGuide)
        }) == true {
            return true
        }
        return layoutGuideConflict
    }

    var layoutGuideConflict: Bool {
        guard let keyboard, keyboard.enabled, let guide = shortcutGuide, guide.enabled else {
            return false
        }
        if let code = guide.keyCode {
            return keyboard.keyCode == code && keyboard.modifiers == (guide.modifiers ?? 0)
        }
        return guide.accepts(keyboard.keyCode)
            && (keyboard.gesture == .hold || guide.delay < KeyboardPress.holdMilliseconds)
    }

    var menuActions: [FinderMenuAction] {
        var actions: [FinderMenuAction] = []
        for rawValue in menuOrder ?? [] {
            guard let action = FinderMenuAction(rawValue: rawValue), !actions.contains(action)
            else { continue }
            actions.append(action)
        }
        if let index = actions.firstIndex(of: .copyPath), !actions.contains(.pathAs) {
            actions.insert(.pathAs, at: index + 1)
        }
        let ordered = actions + FinderMenuAction.allCases.filter { !actions.contains($0) }
        return ordered.filter { $0 != .copySHA256 }
    }

    func shows(_ action: FinderMenuAction) -> Bool {
        switch action {
        case .create: creationEnabled
        case .terminal: terminalEnabled ?? true
        case .copyPath: copyPathEnabled ?? true
        default: !(hiddenItemActions ?? []).contains(action.rawValue)
        }
    }

    mutating func setQuickAction(_ id: String, enabled: Bool) {
        var values = Set(hiddenQuickActions ?? [])
        if enabled { values.remove(id) } else { values.insert(id) }
        hiddenQuickActions = values.sorted()
    }

    mutating func setVisible(_ enabled: Bool, action: FinderMenuAction) {
        switch action {
        case .create: creationEnabled = enabled
        case .terminal: terminalEnabled = enabled
        case .copyPath: copyPathEnabled = enabled
        default:
            var hidden = hiddenItemActions ?? []
            hidden.removeAll { $0 == action.rawValue }
            if !enabled { hidden.append(action.rawValue) }
            hiddenItemActions = hidden
        }
    }

    mutating func moveMenuAction(
        _ action: FinderMenuAction, relativeTo target: FinderMenuAction, after: Bool
    ) {
        menuOrder = menuActions.moving(action, relativeTo: target, after: after, id: \.self).map(
            \.rawValue)
    }

    static let accountHome: URL = {
        // Use the account home even when Finder Sync runs in a container.
        guard let account = getpwuid(getuid()), let home = account.pointee.pw_dir else {
            return FileManager.default.homeDirectoryForCurrentUser
        }
        return URL(fileURLWithPath: String(cString: home), isDirectory: true)
    }()

    static let supportDirectory = accountHome.appending(
        path: "Library/Application Support/MacBeyond", directoryHint: .isDirectory)
    static let directory = accountHome.appending(
        path: ".config/macbeyond", directoryHint: .isDirectory)

    static func read(from directory: URL = Self.directory) throws -> Self {
        let file = directory.appending(path: "config.toml")
        do {
            return try TOMLDecoder().decode(Self.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return directory == Self.directory ? try loadLegacy(from: supportDirectory) : Self()
        }
    }

    static func load(from directory: URL = Self.directory) -> Self {
        do { return try read(from: directory) } catch {
            ErrorLog.record("Read config.toml", error, directory: directory)
            return Self()
        }
    }

    static func migrate(
        from legacyDirectory: URL = supportDirectory,
        to directory: URL = Self.directory,
        theme: SettingsTheme?,
        liquidGlass: Bool?
    ) throws {
        let file = directory.appending(path: "config.toml")
        do {
            _ = try Data(contentsOf: file)
            return
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            var preferences = try loadLegacy(from: legacyDirectory)
            preferences.theme = preferences.theme ?? theme ?? .system
            preferences.liquidGlass = preferences.liquidGlass ?? liquidGlass ?? true
            try preferences.save(to: directory)
        }
    }

    private static func loadLegacy(from directory: URL) throws -> Self {
        let file = directory.appending(path: "FinderSettings.json")
        do {
            return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return Self()
        }
    }

    mutating func movePreset(_ id: String, relativeTo targetID: String, after: Bool) {
        presets = presets.moving(id, relativeTo: targetID, after: after, id: \.id)
    }

    func save(to directory: URL = Self.directory) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "config.toml")
        do {
            _ = try TOMLDecoder().decode(Self.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // A missing file can be created. Preserve existing files that cannot be decoded.
        }
        try TOMLEncoder().encode(self).write(to: file, options: .atomic)
    }
}

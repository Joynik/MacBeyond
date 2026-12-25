import AppKit
import FinderSync

extension FinderExtension {
    func addSubmenu(
        _ action: FinderMenuAction, to menu: NSMenu, isItem: Bool, urls: [URL],
        preferences: Preferences
    ) {
        let language = preferences.language ?? .system
        let options = preferences.finderOptions
        let children = NSMenu()
        children.autoenablesItems = false
        func append(_ title: String, _ key: String, image: NSImage? = nil, enabled: Bool = true) {
            let entry = NSMenuItem(title: title, action: #selector(runExtra(_:)), keyEquivalent: "")
            let token = (isItem ? "i" : "c") + key
            entry.tag = tags.add(token)
            entry.target = self
            entry.image = image
            entry.isEnabled = enabled
            children.addItem(entry)
        }
        switch action {
        case .openWith:
            for app in options.applications where app.enabled {
                guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.id)
                else { continue }
                let image = NSWorkspace.shared.icon(forFile: url.path)
                image.size = NSSize(width: 16, height: 16)
                append(url.deletingPathExtension().lastPathComponent, "app:" + app.id, image: image)
            }
        case .tools:
            let title = HiddenFilesState.showsHidden ? "Hide Hidden Files" : "Show Hidden Files"
            append(language.text(title), "hidden")
        case .hashes, .pathAs:
            let formats = (action == .hashes ? FileFormat.hashes : FileFormat.paths).filter(
                preferences.includesFormat)
            guard !formats.isEmpty else { return }
            guard action != .hashes || (isItem && regularFiles(urls)) else { return }
            var git = GitPathCache()
            for format in formats {
                let enabled = available(format, urls: urls, git: &git)
                append(language.text(format.title), format.rawValue, enabled: enabled)
            }
        default: return
        }
        guard !children.items.isEmpty else { return }
        let parent = NSMenuItem(title: language.text(action.title), action: nil, keyEquivalent: "")
        parent.image = NSImage(systemSymbolName: action.icon, accessibilityDescription: nil)
        parent.submenu = children
        menu.addItem(parent)
    }

    private func available(_ format: FileFormat, urls: [URL], git: inout GitPathCache) -> Bool {
        switch format {
        case .git: urls.allSatisfy { git.path($0) != nil }
        case .home: urls.allSatisfy { format.path($0) != nil }
        default: true
        }
    }

    private func regularFiles(_ urls: [URL]) -> Bool {
        urls.allSatisfy {
            (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }

    @objc private func runExtra(_ sender: NSMenuItem) {
        guard let token = tags[sender.tag] else { return }
        let key = String(token.dropFirst())
        let urls = menuTargets(isItem: token.hasPrefix("i"))
        guard let first = urls.first else { return }
        var request = FinderRequest(additionalItems: Array(urls.dropFirst()), folder: first)
        if key == "hidden" {
            request.toggleHidden = true
        } else if key.hasPrefix("app:") {
            request.applicationID = String(key.dropFirst(4))
        } else {
            request.format = FileFormat(rawValue: key)
            request.clipboardRevision = NSPasteboard.general.changeCount
        }
        submit(request, errorTitle: "Could Not Perform Finder Action")
    }
}

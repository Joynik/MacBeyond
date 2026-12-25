import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum ChoicePanel {
    static func pick(folder: Bool = false) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = folder
        panel.canChooseFiles = !folder
        if !folder {
            panel.allowedContentTypes = [.applicationBundle]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
        }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return folder ? url.path : Bundle(url: url)?.bundleIdentifier
    }
}

struct AppTitle: View {
    let id: String
    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(
                width: 18, height: 18)
            Text(url.deletingPathExtension().lastPathComponent)
        } else {
            Text(id).foregroundStyle(.secondary)
        }
    }
}

struct ListButtons: View {
    let index: Int
    let count: Int
    let edit: (Int?) -> Void
    var body: some View {
        HStack {
            Button("Move Up", systemImage: "chevron.up") { edit(index - 1) }.disabled(index == 0)
            Button("Move Down", systemImage: "chevron.down") { edit(index + 1) }.disabled(
                index + 1 >= count)
            Button("Remove", systemImage: "minus.circle") { edit(nil) }
        }.labelStyle(.iconOnly).buttonStyle(.borderless)
    }
}

struct FinderLists: View {
    let options: FinderOptions
    let change: EditPreferences

    var body: some View {
        Section("Open In") {
            ForEach(Array(options.applications.enumerated()), id: \.element.id) { index, app in
                HStack {
                    Toggle(
                        app.id,
                        isOn: Binding(
                            get: { app.enabled },
                            set: { enabled in
                                _ = change { prefs in
                                    guard
                                        let current = prefs.finderOptions.applications.firstIndex(
                                            where: { $0.id == app.id })
                                    else { return }
                                    prefs.finderOptions.applications[current].enabled = enabled
                                }
                            })
                    ).labelsHidden().toggleStyle(.checkbox)
                    AppTitle(id: app.id)
                    Spacer()
                    ListButtons(index: index, count: options.applications.count) { target in
                        _ = change { prefs in
                            prefs.finderOptions.applications.moveOrRemove(
                                app.id, delta: target.map { $0 - index })
                        }
                    }
                }
            }
            Button("Add Application…", systemImage: "plus") {
                guard let id = ChoicePanel.pick() else { return }
                _ = change { prefs in
                    guard !prefs.finderOptions.applications.contains(where: { $0.id == id })
                    else { return }
                    prefs.finderOptions.applications.append(AppChoice(id: id))
                }
            }
        }
        Section("Favorite Folders") {
            Toggle(
                "Enable Favorite Folders",
                isOn: Binding(
                    get: { options.favoritesEnabled },
                    set: { value in
                        _ = change { $0.finderOptions.favoritesEnabled = value }
                    }))
            ForEach(Array(options.favorites.enumerated()), id: \.element.id) { index, folder in
                HStack {
                    Text(folder.id).lineLimit(1).truncationMode(.middle).help(folder.id)
                    Spacer()
                    KeyField(shortcut: folder.shortcut) { key in
                        _ = change { prefs in
                            guard
                                let current = prefs.finderOptions.favorites.firstIndex(where: {
                                    $0.id == folder.id
                                })
                            else { return }
                            prefs.finderOptions.favorites[current].shortcut = key
                        }
                    }
                    ListButtons(index: index, count: options.favorites.count) { target in
                        _ = change { prefs in
                            prefs.finderOptions.favorites.moveOrRemove(
                                folder.id, delta: target.map { $0 - index })
                        }
                    }
                }
            }
            Button("Add Folder…", systemImage: "plus") {
                guard let path = ChoicePanel.pick(folder: true) else { return }
                _ = change { prefs in
                    guard !prefs.finderOptions.favorites.contains(where: { $0.id == path })
                    else { return }
                    prefs.finderOptions.favorites.append(FavoriteFolder(id: path))
                }
            }
        }
        Section("Finder Keyboard") {
            Toggle(
                "Open Files and Folders with Return",
                isOn: Binding(
                    get: { options.openOnReturn },
                    set: { value in
                        _ = change { $0.finderOptions.openOnReturn = value }
                    }))
            LabeledContent("Rename") {
                KeyField(shortcut: options.rename, allowSingle: true) { key in
                    _ = change { $0.finderOptions.rename = key }
                }
            }
            Text("Requires Accessibility and permission to control Finder.").font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct FavoriteMenu: View {
    let favorites: [FavoriteFolder]
    var body: some View {
        if !favorites.isEmpty {
            Menu("Favorite Folders", systemImage: "folder") {
                ForEach(favorites) { folder in
                    Button(folder.url.lastPathComponent) {
                        NSWorkspace.shared.open(folder.url)
                    }.help(folder.id)
                }
            }
        }
    }
}

extension Array where Element: Identifiable {
    fileprivate mutating func moveOrRemove(_ id: Element.ID, delta: Int?) {
        guard let index = firstIndex(where: { $0.id == id }) else { return }
        if let delta {
            guard indices.contains(index + delta) else { return }
            swapAt(index, index + delta)
        } else {
            remove(at: index)
        }
    }
}

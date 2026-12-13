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
                                var apps = options.applications
                                apps[index].enabled = enabled
                                _ = change { $0.finderOptions.applications = apps }
                            })
                    ).labelsHidden().toggleStyle(.checkbox)
                    AppTitle(id: app.id)
                    Spacer()
                    ListButtons(index: index, count: options.applications.count) { target in
                        var apps = options.applications
                        apps.remove(at: index)
                        if let target { apps.insert(app, at: target) }
                        _ = change { $0.finderOptions.applications = apps }
                    }
                }
            }
            Button("Add Application…", systemImage: "plus") {
                guard let id = ChoicePanel.pick(),
                    !options.applications.contains(where: { $0.id == id })
                else { return }
                _ = change { $0.finderOptions.applications.append(AppChoice(id: id)) }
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
                        var favorites = options.favorites
                        favorites[index].shortcut = key
                        _ = change { $0.finderOptions.favorites = favorites }
                    }
                    ListButtons(index: index, count: options.favorites.count) { target in
                        var favorites = options.favorites
                        favorites.remove(at: index)
                        if let target { favorites.insert(folder, at: target) }
                        _ = change { $0.finderOptions.favorites = favorites }
                    }
                }
            }
            Button("Add Folder…", systemImage: "plus") {
                guard let path = ChoicePanel.pick(folder: true),
                    !options.favorites.contains(where: { $0.id == path })
                else { return }
                _ = change { $0.finderOptions.favorites.append(FavoriteFolder(id: path)) }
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

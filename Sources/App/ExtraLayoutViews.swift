import Carbon.HIToolbox
import SwiftUI

struct ExtraLayoutSettings: View {
    let switcher: KeyboardSwitcher
    let save: ((inout KeyboardPreferences) -> Void) -> Void
    @State private var query = ""
    @State private var expanded = false

    var body: some View {
        Section("Additional Layouts") {
            let ids = switcher.preferences.extraLayoutIDs ?? []
            Text("Choose layouts to add or remove from macOS using the menu bar.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(switcher.extraLayouts.layouts.filter { ids.contains($0.id) }) { layout in
                HStack {
                    Text(layout.name)
                    Spacer()
                    Button {
                        save { $0.extraLayoutIDs?.removeAll { $0 == layout.id } }
                    } label: {
                        Label("Remove from Menu", systemImage: "minus.circle").labelStyle(.iconOnly)
                    }.buttonStyle(.borderless).help("Remove from Menu")
                }
            }
            Button {
                query = ""
                expanded = true
            } label: {
                Label("Add Layout…", systemImage: "plus")
            }
            .popover(isPresented: $expanded) { picker(ids) }
            Toggle(
                "Activate Layout When Added",
                isOn: Binding(
                    get: { switcher.preferences.activateExtraLayout ?? true },
                    set: { value in save { $0.activateExtraLayout = value } }))
        }
    }

    private func picker(_ ids: [String]) -> some View {
        let matches = switcher.extraLayouts.layouts.filter {
            !ids.contains($0.id) && (query.isEmpty || $0.name.localizedStandardContains(query))
        }
        return VStack {
            TextField("Search Layouts", text: $query)
            List(matches) { layout in
                Button {
                    save { $0.extraLayoutIDs = ids + [layout.id] }
                    expanded = false
                } label: {
                    Text(layout.name).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            .overlay { if matches.isEmpty { Text("No Matching Layouts") } }
        }.padding().frame(width: 320, height: 340)
    }
}

struct OrderedLayoutSettings: View {
    let switcher: KeyboardSwitcher
    let save: ((inout KeyboardPreferences) -> Void) -> Void
    var body: some View {
        Section("Input Sources") {
            Text("Choose at least two input sources in switching order.")
                .foregroundStyle(.secondary)
            if switcher.sources.isEmpty {
                Text("No selectable input sources").foregroundStyle(.secondary)
            }
            ForEach(switcher.sources) { source in
                let index = switcher.preferences.sourceIDs.firstIndex(of: source.id)
                HStack {
                    Toggle(
                        isOn: Binding(
                            get: { index != nil },
                            set: { selected in
                                save { preferences in
                                    preferences.sourceIDs.removeAll { $0 == source.id }
                                    if selected { preferences.sourceIDs.append(source.id) }
                                }
                            }
                        )
                    ) {
                        Text(source.name)
                    }
                    .toggleStyle(.checkbox)
                    Spacer()
                    if let index {
                        Text(verbatim: "\(index + 1)")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 22, height: 22)
                            .background(
                                Color.accentColor.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 5)
                            )
                            .help("Switching Order")
                            .accessibilityLabel(Text("Switching Order"))
                            .accessibilityValue(Text(verbatim: "\(index + 1)"))
                    }
                }
                .frame(minHeight: 22)
            }
        }
    }
}

struct ExtraLayoutMenu: View {
    let switcher: KeyboardSwitcher
    let language: AppLanguage

    var body: some View {
        let manager = switcher.extraLayouts
        let layouts = switcher.preferences.activeLayoutIDs.compactMap { id in
            manager.layouts.first { $0.id == id }
        }
        if !layouts.isEmpty {
            Divider()
            Text("Additional Layouts")
            ForEach(layouts) { layout in
                let active = switcher.sources.contains { $0.id == layout.id }
                Toggle(
                    layout.name,
                    isOn: Binding(
                        get: { active },
                        set: { enabled in
                            Task { await change(layout.id, enabled: enabled) }
                        })
                ).disabled(manager.busy || (active && switcher.sources.count <= 1))
            }
        }
    }

    private func change(_ id: String, enabled: Bool) async {
        guard switcher.preferences.activeLayoutIDs.contains(id) else { return }
        defer { switcher.refresh() }
        do {
            try await switcher.extraLayouts.change(
                id, enabled: enabled,
                activate: switcher.preferences.activateExtraLayout ?? true)
        } catch {
            ErrorLog.record("Change keyboard layout", error)
            let alert = NSAlert(error: error)
            alert.messageText = language.text("Could Not Change Keyboard Layout")
            NSApp.activate()
            alert.runModal()
        }
    }
}

extension GuideModifier {
    var title: LocalizedStringKey {
        switch self {
        case .control: "⌃ Control"
        case .option: "⌥ Option"
        case .shift: "⇧ Shift"
        case .command: "⌘ Command"
        }
    }
}

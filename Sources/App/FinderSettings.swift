import FinderSync
import SwiftUI

struct FinderSettings: View {
    let language: AppLanguage
    @State private var preferences = Preferences.load()
    @State private var editing: Preset?
    @State private var error: String?
    @State private var extensionEnabled = FIFinderSyncController.isExtensionEnabled

    var body: some View {
        Form {
            if !extensionEnabled {
                Section("Integration") {
                    SettingsStatus(title: "Finder Extension Is Disabled", isPositive: false)
                    Button("Open Finder Extension Settings", systemImage: "arrow.up.right.square") {
                        FIFinderSyncController.showExtensionManagementInterface()
                    }
                }
            }
            FinderVisibility(preferences: preferences, change: change)
            FinderLists(options: preferences.finderOptions, change: change)
            Section("Paste in Finder") {
                Toggle(
                    "Paste Text or Images as Files with ⌘V",
                    isOn: Binding(
                        get: { preferences.pasteAsFile ?? false },
                        set: { enabled in change { $0.pasteAsFile = enabled } }))
                Text("Requires Accessibility and permission to control Finder.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Create Menu") {
                Text("Presets")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                VStack(spacing: 0) {
                    ForEach(preferences.presets) { preset in
                        presetRow(preset)
                    }
                }
                Button("Add Preset…", systemImage: "plus") {
                    error = nil
                    editing = Preset(name: "")
                }
            }
            Section("Open in Terminal") {
                Picker(
                    "Default Terminal",
                    selection: Binding(
                        get: { preferences.terminal ?? .warp },
                        set: { terminal in change { $0.terminal = terminal } })
                ) {
                    ForEach(FinderTerminal.allCases, id: \.self) { terminal in
                        Text(language.text(terminal.name)).tag(terminal)
                    }
                }
            }
            Section("Finder Menu Order") {
                VStack(spacing: 0) {
                    ForEach(preferences.menuActions, id: \.self) { action in
                        menuOrderRow(action)
                    }
                }
            }
            if editing == nil, let error { SettingsError(message: error) }
        }
        .formStyle(.grouped)
        .onAppear(perform: refreshExtension)
        .onReceive(NotificationCenter.default.publisher(for: Preferences.didSave)) { note in
            if let saved = note.object as? Preferences { preferences = saved }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            refreshExtension()
        }
        .sheet(item: $editing) { preset in
            PresetEditor(preset: preset, error: $error, language: language) { save($0) }
        }
    }

    private func menuOrderRow(_ action: FinderMenuAction) -> some View {
        HStack(spacing: 10) {
            dragHandle(id: action.dragID) {
                Label(language.text(action.title), systemImage: action.icon)
            }
            Label(language.text(action.title), systemImage: action.icon)
                .foregroundStyle(preferences.shows(action) ? .primary : .secondary)
            Spacer()
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .modifier(
            PresetInsertion { id, edge in
                guard let moved = FinderMenuAction.allCases.first(where: { $0.dragID == id }),
                    moved != action
                else { return }
                change { $0.moveMenuAction(moved, relativeTo: action, after: edge == .bottom) }
            })
    }

    private func presetRow(_ preset: Preset) -> some View {
        HStack(spacing: 10) {
            dragHandle(id: preset.id) {
                presetLabel(preset)
                Spacer(minLength: 35)
                Image(systemName: preset.enabled ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(.secondary)
            }
            Toggle(
                isOn: Binding(
                    get: { preset.enabled },
                    set: { enabled in
                        var updated = preset
                        updated.enabled = enabled
                        _ = save(updated)
                    })
            ) {
                presetLabel(preset)
            }
            Button("Edit…", systemImage: "pencil") {
                error = nil
                editing = preset
            }
            .labelStyle(.iconOnly)
            .help("Edit…")
            if !preset.isBuiltIn {
                Button("Delete", systemImage: "trash") {
                    change { $0.presets.removeAll { $0.id == preset.id } }
                }
                .labelStyle(.iconOnly)
                .help("Delete")
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .modifier(
            PresetInsertion { id, edge in
                guard id != preset.id,
                    preferences.presets.contains(where: { $0.id == id })
                else { return }
                change { $0.movePreset(id, relativeTo: preset.id, after: edge == .bottom) }
            })
    }

    private func presetLabel(_ preset: Preset) -> some View {
        HStack(spacing: 8) {
            IconView(icon: preset.icon)
            Text(preset.menuTitle(in: language))
        }
    }

    private func dragHandle<Preview: View>(
        id: String, @ViewBuilder preview: @escaping () -> Preview
    ) -> some View {
        Image(systemName: "line.3.horizontal")
            .foregroundStyle(.secondary)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .draggable(PresetDrag(id: id)) {
                HStack(spacing: 10) {
                    Image(systemName: "line.3.horizontal")
                        .foregroundStyle(.secondary)
                    preview()
                }
                .padding(10)
                .frame(minWidth: 300)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(.dragPreview, RoundedRectangle(cornerRadius: 8))
            }
            .help("Drag to Reorder")
            .accessibilityLabel("Drag to Reorder")
    }

    private func refreshExtension() {
        extensionEnabled = FIFinderSyncController.isExtensionEnabled
    }

    @discardableResult
    private func change(_ update: (inout Preferences) -> Void) -> Bool {
        var updated = Preferences.load()
        update(&updated)
        guard !updated.hasShortcutConflict() else {
            error = language.text("Shortcut Already in Use")
            return false
        }
        do {
            try updated.save()
            preferences = updated
            error = nil
            return true
        } catch {
            ErrorLog.record("Save FinderSettings settings", error)
            self.error = error.localizedDescription
            return false
        }
    }

    private func save(_ preset: Preset) -> Bool {
        change {
            if let index = $0.presets.firstIndex(where: { $0.id == preset.id }) {
                $0.presets[index] = preset
            } else {
                $0.presets.append(preset)
            }
        }
    }
}

private struct PresetEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var preset: Preset
    @Binding var error: String?
    let language: AppLanguage
    let save: (Preset) -> Bool

    var body: some View {
        Form {
            if preset.isBuiltIn {
                LabeledContent("Name", value: preset.title(in: language))
            } else {
                TextField("Name", text: $preset.name)
                TextField("Extension", text: $preset.fileExtension, prompt: Text("ini"))
            }
            Picker("Icon", selection: $preset.icon) {
                ForEach(PresetIcon.allCases) { icon in
                    HStack {
                        IconView(icon: icon)
                        Text(icon.title(in: language))
                    }
                    .tag(icon)
                }
            }
            if let error { SettingsError(message: error) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save") {
                    if save(normalized) { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
            }
        }
        .padding()
        .frame(width: 370)
    }

    private var normalized: Preset {
        var result = preset
        result.name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
        result.fileExtension = preset.fileExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.fileExtension.hasPrefix(".") { result.fileExtension.removeFirst() }
        return result
    }

    private var isValid: Bool {
        let value = normalized
        return value.isBuiltIn
            || (!value.name.isEmpty && value.name != "." && value.name != ".."
                && value.name.rangeOfCharacter(
                    from: CharacterSet(charactersIn: "/:\0").union(.controlCharacters)) == nil
                && value.fileExtension.unicodeScalars.allSatisfy {
                    CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-"
                })
    }
}

private struct IconView: View {
    let icon: PresetIcon

    var body: some View {
        if let image = icon.image {
            Image(nsImage: image).renderingMode(.template)
        }
    }
}

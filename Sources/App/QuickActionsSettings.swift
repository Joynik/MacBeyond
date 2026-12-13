import SwiftUI
import UniformTypeIdentifiers

struct QuickActionsSettings: View {
    let actions: QuickActions
    @State private var error: String?
    @State private var draggedGroup: String?
    private static let orderType = UTType(exportedAs: "local.macbeyond.quick-action-order")

    var body: some View {
        Form {
            ForEach(actions.groups, id: \.0) { title, group in
                Section {
                    ForEach(group) { action in
                        commandRow(action, in: title)
                    }
                } header: {
                    groupHeader(title)
                }
            }
            if let error { SettingsError(message: error) }
        }
        .formStyle(.grouped)
    }

    private func groupHeader(_ title: String) -> some View {
        let label = Text(LocalizedStringKey(title))
        return HStack(spacing: 10) {
            dragHandle(title, group: nil, tooltip: "Drag to Reorder Group") { label }
            label
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .modifier(
            PresetInsertion(
                contentType: Self.orderType, acceptsDrop: { draggedGroup == nil },
                insert: { source, edge in
                    change { try actions.moveGroup(source, to: title, after: edge == .bottom) }
                }
            ))
    }

    private func commandRow(_ action: QuickAction, in group: String) -> some View {
        let label = Label(LocalizedStringKey(action.rawValue), systemImage: action.icon())
        return HStack(spacing: 10) {
            dragHandle(action.id, group: group, tooltip: "Drag to Reorder Command") { label }
            Toggle(
                isOn: Binding {
                    !actions.hidden.contains(action.id)
                } set: { enabled in
                    change { try actions.show(action, enabled: enabled) }
                }
            ) {
                label
            }
            .toggleStyle(.switch)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .modifier(
            PresetInsertion(
                contentType: Self.orderType, acceptsDrop: { draggedGroup == group },
                insert: { source, edge in
                    change {
                        try actions.moveCommand(
                            source, to: action.id, after: edge == .bottom, in: group)
                    }
                }
            ))
    }

    private func dragHandle<Preview: View>(
        _ id: String, group: String?, tooltip: LocalizedStringKey,
        @ViewBuilder preview: () -> Preview
    ) -> some View {
        Image(systemName: "line.3.horizontal")
            .foregroundStyle(.secondary)
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
            .help(Text(tooltip))
            .accessibilityLabel(Text(tooltip))
            .onDrag {
                draggedGroup = group
                let provider = NSItemProvider()
                provider.registerDataRepresentation(
                    forTypeIdentifier: Self.orderType.identifier, visibility: .ownProcess
                ) { completion in
                    completion(Data(id.utf8), nil)
                    return nil
                }
                return provider
            } preview: {
                preview()
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
            }
    }

    private func change(_ update: () throws -> Void) {
        do {
            try update()
            error = nil
        } catch {
            ErrorLog.record("Save QuickActionsSettings settings", error)
            self.error = error.localizedDescription
        }
    }
}

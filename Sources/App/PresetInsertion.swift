import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

struct PresetDrag: Transferable {
    static let contentType = UTType(exportedAs: "local.macbeyond.preset-order")
    let id: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: contentType) { Data($0.id.utf8) }
    }
}

struct PresetInsertion: ViewModifier {
    var contentType = PresetDrag.contentType
    var acceptsDrop: () -> Bool = { true }
    let insert: (String, Edge) -> Void
    @State private var height: CGFloat = 0
    @State private var edge: Edge?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: { height = $0 })
            .overlay(alignment: edge == .top ? .top : .bottom) {
                if let edge {
                    Rectangle()
                        .fill(Color.accentColor)
                        .frame(height: 2)
                        .offset(y: edge == .top ? -1 : 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onDrop(
                of: [contentType],
                delegate: InsertionDrop(
                    height: height, edge: $edge, contentType: contentType,
                    acceptsDrop: acceptsDrop, insert: insert
                )
            )
    }
}

private struct InsertionDrop: DropDelegate {
    let height: CGFloat
    @Binding var edge: Edge?
    let contentType: UTType
    let acceptsDrop: () -> Bool
    let insert: (String, Edge) -> Void

    func validateDrop(info: DropInfo) -> Bool { acceptsDrop() }

    func dropEntered(info: DropInfo) {
        edge = insertionEdge(for: info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        edge = insertionEdge(for: info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        edge = nil
    }

    func performDrop(info: DropInfo) -> Bool {
        let destination = insertionEdge(for: info)
        edge = nil
        guard let provider = info.itemProviders(for: [contentType]).first else {
            return false
        }
        let typeID = contentType.identifier
        _ = provider.loadDataRepresentation(forTypeIdentifier: typeID) { data, _ in
            guard let data, let id = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async { insert(id, destination) }
        }
        return true
    }

    private func insertionEdge(for info: DropInfo) -> Edge {
        info.location.y < height / 2 ? .top : .bottom
    }
}

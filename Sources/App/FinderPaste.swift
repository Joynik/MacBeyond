import AppKit

enum FinderPaste {
    enum Payload: Sendable {
        case image(Data, png: Bool, fallback: String?)
        case text(String)

        func save(in folder: URL, language: AppLanguage) throws -> URL {
            let directory = try FinderFileTransfer.localDirectory(folder)
            switch self {
            case .image(let image, let png, let fallback):
                guard let bitmap = NSBitmapImageRep(data: image) else {
                    if let fallback {
                        return try Payload.text(fallback).save(in: directory, language: language)
                    }
                    throw CocoaError(.fileReadCorruptFile)
                }
                let isPNG = png && image.starts(with: [137, 80, 78, 71, 13, 10, 26, 10])
                guard let data = isPNG ? image : bitmap.representation(using: .png, properties: [:])
                else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let preset = Preset(name: language.text("Pasted Image"), fileExtension: "png")
                return try CreateItem.run(preset, in: directory, language: language, contents: data)
            case .text(let text):
                let preset = Preset(name: language.text("Pasted Text"), fileExtension: "txt")
                return try CreateItem.run(
                    preset, in: directory, language: language, contents: Data(text.utf8))
            }
        }
    }

    static func accepts(_ board: NSPasteboard) -> Bool {
        let types = board.types ?? []
        guard !types.contains(.fileURL),
            !types.contains(NSPasteboard.PasteboardType("NSFilenamesPboardType")),
            !types.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")),
            !types.contains(NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        else { return false }
        return types.contains(.string) || types.contains(.png) || types.contains(.tiff)
    }

    static func snapshot(_ board: NSPasteboard) throws -> Payload {
        guard accepts(board) else { throw CocoaError(.fileReadUnsupportedScheme) }
        let png = board.data(forType: .png)
        if let image = png ?? board.data(forType: .tiff) {
            return .image(image, png: png != nil, fallback: board.string(forType: .string))
        }
        guard let text = board.string(forType: .string) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return .text(text)
    }

    static func save(_ board: NSPasteboard, in folder: URL, language: AppLanguage) throws -> URL {
        try snapshot(board).save(in: folder, language: language)
    }
}

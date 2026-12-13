import AppKit

enum FinderPaste {
    static func accepts(_ board: NSPasteboard) -> Bool {
        let types = board.types ?? []
        guard !types.contains(.fileURL),
            !types.contains(NSPasteboard.PasteboardType("NSFilenamesPboardType")),
            !types.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")),
            !types.contains(NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        else { return false }
        return types.contains(.string) || types.contains(.png) || types.contains(.tiff)
    }

    static func save(_ board: NSPasteboard, in folder: URL, language: AppLanguage) throws -> URL {
        guard accepts(board) else { throw CocoaError(.fileReadUnsupportedScheme) }
        let directory = try FinderFileTransfer.localDirectory(folder)
        let data: Data
        let preset: Preset
        let image = board.data(forType: .png) ?? board.data(forType: .tiff)
        if let image, let bitmap = NSBitmapImageRep(data: image) {
            guard let png = bitmap.representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            data = png
            preset = Preset(name: language.text("Pasted Image"), fileExtension: "png")
        } else if let text = board.string(forType: .string) {
            data = Data(text.utf8)
            preset = Preset(name: language.text("Pasted Text"), fileExtension: "txt")
        } else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try CreateItem.run(preset, in: directory, language: language, contents: data)
    }
}

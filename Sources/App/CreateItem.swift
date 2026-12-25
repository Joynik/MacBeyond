import Foundation

enum CreateItem {
    static func run(
        _ preset: Preset, in folder: URL, language: AppLanguage, contents: Data = Data()
    ) throws -> URL {
        let fileManager = FileManager.default
        let title = preset.title(in: language)
        let invalidCharacters = CharacterSet(charactersIn: "/:").union(.controlCharacters)
        for number in 1...10_000 {
            let name = number == 1 ? title : "\(title) \(number)"
            let filename = preset.fileExtension.isEmpty ? name : "\(name).\(preset.fileExtension)"
            try Task.checkCancellation()
            guard !name.isEmpty, name != ".", name != "..",
                filename.rangeOfCharacter(from: invalidCharacters) == nil
            else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            let destination = folder.appending(
                path: filename, directoryHint: preset.id == "folder" ? .isDirectory : .notDirectory)
            do {
                if preset.id == "folder" {
                    try fileManager.createDirectory(
                        at: destination, withIntermediateDirectories: false)
                } else {
                    try contents.write(to: destination, options: .withoutOverwriting)
                }
                return destination
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }
}

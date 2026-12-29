import Foundation

/// The measurement tool loads a copy in a disposable profile. The app never
/// selects a campaign save or copies it for an FPS test.
enum CampaignSave {
    struct Invalid: Error, CustomStringConvertible {
        let description: String
    }

    static func prepare(_ save: URL, in data: URL, game: Game) throws {
        let fm = FileManager.default
        let ext = game == .cop ? "scop" : "sav"
        let properties = try save.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard save.pathExtension.lowercased() == ext, properties.isRegularFile == true,
              let length = properties.fileSize, (13...268_435_456).contains(length) else {
            throw Invalid(description: "Select a .\(ext) save for \(game.englishTitle).")
        }
        let input = try FileHandle(forReadingFrom: save)
        defer { try? input.close() }
        guard try input.read(upToCount: 4) == Data(repeating: 0xff, count: 4) else {
            throw Invalid(description: "Invalid save header.")
        }
        let saves = data.appending(path: "savedgames")
        try fm.createDirectory(at: saves, withIntermediateDirectories: true)
        try fm.copyItem(at: save, to: saves.appending(path: "benchmark.\(ext)"))
    }
}

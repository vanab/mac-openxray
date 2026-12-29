import Foundation

enum Game: String, CaseIterable, Identifiable, Sendable {
    case soc, cs, cop

    var id: String { rawValue }
    func title(_ strings: LauncherStrings) -> String { strings("game.\(rawValue)") }

    var version: String {
        switch self {
        case .soc: "1.0006"
        case .cs: "1.5.10"
        case .cop: "1.6.02"
        }
    }
    var englishTitle: String {
        switch self {
        case .soc: "Shadow of Chernobyl"
        case .cs: "Clear Sky"
        case .cop: "Call of Pripyat"
        }
    }

    var configDirectory: String { self == .soc ? "config" : "configs" }
    var saveExtension: String { self == .cop ? "scop" : "sav" }
    var fileSystem: String { self == .soc ? "soc/fsgame.ltx" : "fsgame.ltx" }
    func archiveHint(_ strings: LauncherStrings) -> String {
        strings(self == .soc ? "folder.archives" : "folder.subfolders")
    }

    var profile: URL {
        let path = "OpenXRay/\(rawValue)"
        return URL.applicationSupportDirectory.appending(path: path, directoryHint: .isDirectory)
    }

    var lastDirectoryKey: String { "GameFolder.\(rawValue)" }

    func suggestedDirectory(in defaults: UserDefaults = .standard) -> URL? {
        let manager = FileManager.default
        if let path = defaults.string(forKey: lastDirectoryKey) {
            return URL(filePath: path, directoryHint: .isDirectory)
        }
        // Only inspect well-known install paths. Never start an installation implicitly.
        let steam = "Steam/steamapps/common/Stalker \(englishTitle)"
        var candidates = [
            URL.applicationSupportDirectory.appending(path: steam),
            URL.homeDirectory.appending(path: "Games/STALKER \(englishTitle)"),
            URL.applicationSupportDirectory.appending(path: "GSC Game World/S.T.A.L.K.E.R. - \(englishTitle)")
        ]
        let bottles = URL.applicationSupportDirectory.appending(path: "CrossOver/Bottles")
        for bottle in (try? manager.contentsOfDirectory(at: bottles, includingPropertiesForKeys: nil)) ?? [] {
            let disk = bottle.appending(path: "drive_c")
            candidates.append(disk.appending(path: "GOG Games/STALKER \(englishTitle)"))
            candidates.append(disk.appending(path: "Program Files (x86)/\(steam)"))
        }
        let marker = self == .soc ? "gamedata.db0" : "resources"
        return candidates.first { manager.fileExists(atPath: $0.appending(path: marker).path) }
    }
}

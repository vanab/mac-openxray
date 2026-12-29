import Foundation

/// Language archives on the retail media. This choice does not set the launcher language.
enum GOGContentLanguage: String, CaseIterable, Identifiable, Sendable {
    case en = "en-US", ru = "ru-RU", uk = "uk-UA", de = "de-DE", pl = "pl-PL"

    var id: String { rawValue }
    var language: LauncherLanguage {
        switch self {
        case .en: .en
        case .ru: .ru
        case .uk: .uk
        case .de: .de
        case .pl: .pl
        }
    }
}

struct GOGInstaller: Identifiable, Sendable {
    struct Archive: Equatable, Sendable {
        let source: String
        let target: String
        init(_ path: String, as target: String? = nil) {
            source = path
            self.target = target ?? path
        }
    }

    let game: Game
    let source: URL
    let volumes: [URL]
    var id: URL { source }
    var folderName: String { "STALKER \(game.englishTitle)" }
    var helper: String { game == .cs ? "unar" : "innoextract" }
    var contentLanguages: [GOGContentLanguage] {
        switch game {
        case .soc: [] // Separate installer for each language.
        case .cs: [.en, .ru, .de, .pl]
        case .cop: GOGContentLanguage.allCases
        }
    }

    init(game: Game, file: URL) throws {
        guard file.isFileURL else { throw LaunchError("gog.wrong", game: game) }
        let name = file.lastPathComponent.lowercased()
        let base = file.deletingPathExtension().lastPathComponent
        let directory = file.deletingLastPathComponent()
        self.game = game
        switch game {
        case .cs:
            let volume = "setup_stalker_cs_2.1.0.10-1.bin"
            guard name == "setup_stalker_cs_2.1.0.10.exe" || name == volume else {
                throw LaunchError("gog.wrong", game: game)
            }
            // All retail databases are in volume 1. Volume 2 finishes the DirectX installer.
            source = name == volume ? file : directory.appending(path: volume)
            volumes = [source]
        case .soc, .cop:
            let prefix = game == .soc ? "setup_s.t.a.l.k.e.r._shadow_of_chernobyl_2.1.0.10_"
                                      : "setup_s.t.a.l.k.e.r._call_of_pripyat_2.1.0.17_"
            guard name.hasPrefix(prefix), name.hasSuffix(".exe"), !name.contains("enhanced") else {
                throw LaunchError("gog.wrong", game: game)
            }
            source = file
            volumes = (1...(game == .cop ? 2 : 1)).map { directory.appending(path: "\(base)-\($0).bin") }
        }
        try validateMedia()
    }

    func validateMedia() throws {
        for file in Set(volumes + [source]) {
            let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard info?.isRegularFile == true, info?.isSymbolicLink == false, (info?.fileSize ?? 0) > 0,
                  FileManager.default.isReadableFile(atPath: file.path) else {
                throw LaunchError("gog.part", file.lastPathComponent)
            }
        }
    }

    func archives(language: GOGContentLanguage) throws -> [Archive] {
        switch game {
        case .soc:
            return "0123456789abcd".map { Archive("gamedata.db\($0)") }
        case .cs:
            let languageFiles: [String]
            switch language {
            case .en: languageFiles = ["support/add/xenglish.db"]
            case .ru: languageFiles = ["game/languages/Ru/xrussian.db"]
            case .de: languageFiles = ["game/languages/Ge/xgerman.db"]
            case .pl: languageFiles = ["game/languages/Pl/xpolish_mpck0.db", "game/languages/Pl/xpolish_p_patch.db"]
            case .uk: throw LaunchError("gog.languageMissing")
            }
            var paths = ["resources/configs.db", "patches/xpatch_10.db"]
            for folder in ["levels", "resources"] {
                paths += (0...2).map { "\(folder)/\(folder).db\($0)" }
            }
            // Match the data layout of a full classic Clear Sky installation.
            let maps = ["agroprom", "atp", "autostation", "bath", "darkvalley", "factory", "firestation",
                        "garbage", "limansk", "lost_village", "military_1", "military_2", "pool", "railroad",
                        "rembasa", "rostok", "sport_center", "training_camp", "workshop"]
            paths += maps.map { "mp/mp_\($0).db" }
            return paths.map { Archive("game/" + $0, as: $0) } + languageFiles.map {
                Archive($0, as: "localization/" + URL(filePath: $0).lastPathComponent)
            }
        case .cop:
            var paths = ["levels/levels.db0", "levels/levels.db1", "patches/xpatch_02.db", "resources/configs.db"]
            paths += (0...4).map { "resources/resources.db\($0)" }
            var voices = ["base_sounds.db", "xefis_movies.db"]
            switch language {
            case .en: voices.append("xenglish.db")
            case .ru: voices.append("xrussian.db")
            case .uk: voices += ["xrussian.db", "xukrainian.db"]
            case .de: voices += ["xgerman.db", "xger_movies.db"]
            case .pl: voices += ["xrus_sounds.db", "xpolish_texts.db", "xxpolish_sounds.db"]
            }
            return (paths + voices.map { "localization/" + $0 }).map { Archive($0) }
        }
    }
}

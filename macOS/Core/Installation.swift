import Foundation

/// Only expose vanilla archives to OpenXRay. Ignore Windows binaries, loose
/// mods, original fsgame.ltx, user settings and saves, even in a writable game.
struct Installation: Sendable {
    let game: Game
    let root: URL
    let archives: [String: URL]

    init(game: Game, root: URL) throws {
        let manager = FileManager.default
        let root = root.standardizedFileURL
        guard root.isFileURL, (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            throw LaunchError("error.directory")
        }
        let children = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        let names = Set(children.map { $0.lastPathComponent.lowercased() })
        let editionMarkers = ["fsgame_cs.ltx", "fsgame_cop.ltx", "fsgame_soc.ltx", "fsgame_shoc.ltx",
                              "goggame-1709591792.info", "amd_fidelityfx_dx12.dll"]
        if !names.isDisjoint(with: editionMarkers) || root.lastPathComponent.localizedStandardContains("Enhanced Edition") {
            throw LaunchError("error.enhanced")
        }
        if game != .soc && (names.contains("gamedata.db0") || names.contains("xr_3da.exe")) {
            throw LaunchError("error.otherGame", game: .soc)
        }
        for other in Game.allCases where other != game {
            if names.contains("stalker-\(other.rawValue).exe") || root.lastPathComponent.localizedStandardContains(other.englishTitle) {
                throw LaunchError("error.otherGame", game: other)
            }
        }

        var found = [String: URL]()
        func register(_ file: URL, as relative: String) throws {
            let properties = try file.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard properties.isRegularFile == true, let size = properties.fileSize, size > 8,
                  manager.isReadableFile(atPath: file.path),
                  (try? Self.checkArchive(file, length: UInt64(size))) == true else {
                throw LaunchError("error.archive", relative)
            }
            guard found[relative] == nil else {
                throw LaunchError("error.duplicate", relative)
            }
            found[relative] = file
        }
        // The 1.0006 databases are in the root. Ignore unrelated files,
        // extra patches and loose mods even if they use a .db extension.
        if game == .soc {
            let required = "0123456789abcd".map { "gamedata.db\($0)" }
            for file in children where required.contains(file.lastPathComponent.lowercased()) {
                try register(file, as: file.lastPathComponent.lowercased())
            }
            if let missing = required.first(where: { found[$0] == nil }) {
                throw LaunchError("error.missingArchive", missing)
            }
        }
        for folder in game == .soc ? [] : ["levels", "resources", "localization", "mp", "patches"] {
            let directory = children.first { $0.lastPathComponent.lowercased() == folder }
            let files = try directory.map {
                try manager.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                                options: .skipsHiddenFiles)
            } ?? []
            let count = found.count
            for file in files {
                let name = file.lastPathComponent.lowercased()
                guard name != "thumbs.db", file.pathExtension.lowercased().wholeMatch(of: /x?db[a-z0-9]*/) != nil else {
                    continue
                }
                try register(file, as: "\(folder)/\(name)")
            }
            if count == found.count && (folder == "levels" || folder == "resources") {
                throw LaunchError("error.folder")
            }
        }
        self.game = game
        self.root = root
        archives = found
    }

    // X-Ray database chunks have little-endian identifiers and byte counts.
    // Seek over payloads so a truncated installation can be caught without
    // decompressing several GB or mapping untrusted offsets in the engine.
    private static func checkArchive(_ file: URL, length: UInt64) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var position: UInt64 = 0
        var payload = false
        var index = false
        for _ in 0..<64 {
            guard position + 8 <= length else { return false }
            try handle.seek(toOffset: position)
            guard let header = try handle.read(upToCount: 8), header.count == 8 else { return false }
            let kind = header.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
            let count = header.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self)) }
            position += 8 + UInt64(count)
            guard position <= length else { return false }
            switch kind & 0x7fff_ffff {
            case 0: payload = true
            case 1: index = count > 0
            default: break
            }
            if position == length { return payload && index }
        }
        return false
    }
}

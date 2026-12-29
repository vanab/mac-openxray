import Foundation

@main
enum GOGImportTests {
    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ message: String) { description = message }
    }

    static func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        if try !condition() { throw Failure(message) }
    }

    @MainActor static func reject(_ key: String, _ work: () async throws -> Void) async throws {
        do { try await work() } catch let error as LaunchError {
            switch error.message {
            case .text(let id, _), .game(let id, _, _):
                try expect(id == key, "Expected \(key), received \(id)")
                return
            default: throw error
            }
        }
        throw Failure("Expected \(key)")
    }

    static func main() async throws {
        let files = FileManager.default
        let root = URL.temporaryDirectory.appending(path: "GOG Тест \(UUID())", directoryHint: .isDirectory)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let volume = root.appending(path: "setup_stalker_cs_2.1.0.10-1.bin")
        let exe = root.appending(path: "setup_stalker_cs_2.1.0.10.exe")
        try Data("Not a program".utf8).write(to: exe)
        try await reject("gog.part") { _ = try GOGInstaller(game: .cs, file: exe) }
        try Data().write(to: volume)
        try await reject("gog.part") { _ = try GOGInstaller(game: .cs, file: volume) }
        try await reject("gog.wrong") { _ = try GOGInstaller(game: .cop, file: exe) }
        try files.removeItem(at: volume)

        let digest = String(repeating: "f", count: 32)
        let line = "98 MD5 \(digest) resources/configs.db"
        let required: Set = ["resources/configs.db"]
        let valid = try GOGImport.manifest("unexpected.dll\n" + line, required: required)
        try expect(valid["resources/configs.db"] == .init(size: 98, digest: digest), "Bad manifest")
        for bad in [line + "\n" + line, "12 MD5 bad resources/configs.db", "0 MD5 \(digest) resources/configs.db"] {
            try await reject("gog.corrupt") { _ = try GOGImport.manifest(bad, required: required) }
        }
        try await reject("gog.incompatible") { _ = try GOGImport.manifest("hello", required: required) }
        for (game, name, count) in [(Game.soc, "shadow_of_chernobyl_2.1.0.10", 1), (.cop, "call_of_pripyat_2.1.0.17", 2)] {
            let stem = "setup_s.t.a.l.k.e.r._\(name)_test"
            let setup = root.appending(path: stem + ".exe")
            try Data([1]).write(to: setup)
            for i in 1...count {
                try await reject("gog.part") { _ = try GOGInstaller(game: game, file: setup) }
                try Data([1]).write(to: root.appending(path: "\(stem)-\(i).bin"))
            }
            let installer = try GOGInstaller(game: game, file: setup)
            for lang in GOGContentLanguage.allCases {
                let paths = try installer.archives(language: lang).map(\.target)
                try expect(paths.count == Set(paths).count, "Duplicate archive")
                try expect(paths.allSatisfy { !$0.contains("..") && !$0.hasPrefix("/") }, "Untrusted path")
                try expect(paths.count >= (game == .soc ? 14 : 12), "Missing data")
            }
            if game == .cop {
                let names = try installer.archives(language: .pl).map(\.source)
                try expect(names.contains("localization/xxpolish_sounds.db"), "Missing Polish audio")
            }
        }

        let generator = Process()
        generator.executableURL = URL(filePath: "/usr/bin/python3")
        generator.arguments = ["-B", "Tests/GOGFixture.py", volume.path]
        try generator.run()
        generator.waitUntilExit()
        try expect(generator.terminationStatus == 0, "Fixture creation failed")
        let original = try Data(contentsOf: volume)
        let installer = try GOGInstaller(game: .cs, file: exe)
        try expect(installer.source == volume, "Wrong archive selected")
        try await reject("gog.languageMissing") { _ = try installer.archives(language: .uk) }
        let destination = root.appending(path: installer.folderName, directoryHint: .isDirectory)
        let helpers = URL(filePath: CommandLine.arguments[1])
        func request(_ language: GOGContentLanguage) -> GOGImport {
            GOGImport(installer: installer, language: language, destination: destination, helpers: helpers)
        }
        try files.createSymbolicLink(at: destination, withDestinationURL: root.appending(path: "missing"))
        try await reject("gog.exists") { _ = try await request(.en).install() }
        try files.removeItem(at: destination)
        guard files.isExecutableFile(atPath: helpers.appending(path: "unar").path) else {
            print("GOG media validation passed. Build unpackers to test extraction.")
            return
        }
        for language in installer.contentLanguages {
            let published = try await request(language).install()
            let game = try Installation(game: .cs, root: published)
            try expect(Set(game.archives.keys) == Set(try installer.archives(language: language).map(\.target)), "Unexpected files")
            try expect(!GOGImport.exists(destination.appending(path: "user.ltx")), "Profile data imported")
            try expect(!GOGImport.exists(destination.appending(path: "bin")), "Windows files imported")
            try await reject("gog.exists") { _ = try await request(language).install() }
            try files.removeItem(at: destination)
        }
        let task = Task {
            try await request(.en).install { _, progress in
                if let progress, progress > 0.85 {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }
        }
        do { _ = try await task.value; throw Failure("Cancelled import published") } catch is CancellationError {}
        try expect(!GOGImport.exists(destination), "Partial installation")
        try await reject("gog.exists") {
            _ = try await request(.ru).install { _, progress in
                if let progress, progress > 0.9 {
                    try? files.createDirectory(at: destination, withIntermediateDirectories: false)
                }
            }
        }
        try expect(try files.contentsOfDirectory(atPath: destination.path).isEmpty, "Replaced a new folder")
        try expect(try files.contentsOfDirectory(atPath: root.path).allSatisfy { !$0.hasPrefix(".openxray-import-") }, "Leaked workspace")
        try expect(try Data(contentsOf: volume) == original, "Modified source media")
        print("GOG manifests, media selection, four archive layouts, cancellation and no-replace checks passed")
    }
}

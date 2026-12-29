import CryptoKit
import Darwin
import Foundation

/// Unpack into a private sibling directory and publish with a single no-replace
/// rename. Never run a Windows executable or take a destination from the media.
actor GOGImport {
    typealias Update = @MainActor @Sendable (LauncherMessage, Double?) -> Void

    struct Record: Equatable {
        let size: Int
        let digest: String
    }

    let installer: GOGInstaller
    let language: GOGContentLanguage
    let destination: URL
    private let helper: URL
    private let files = FileManager.default

    init(installer: GOGInstaller, language: GOGContentLanguage, destination: URL,
         helpers: URL = Bundle.main.bundleURL.appending(path: "Contents/Helpers")) {
        self.installer = installer
        self.language = language
        self.destination = destination
        helper = helpers.appending(path: installer.helper)
    }

    static func exists(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 || errno != ENOENT
    }

    private var commonArguments: [String] {
        let filter = installer.game == .cop ? ["--language", language.rawValue] : []
        return ["-L", "-s", "--exclude-temp", "--no-extract-unknown"] + filter
    }

    static func manifest(_ listing: String, required: Set<String>) throws -> [String: Record] {
        var result: [String: Record] = [:]
        for line in listing.split(whereSeparator: \.isNewline) {
            let fields = line.split(maxSplits: 3, whereSeparator: \.isWhitespace)
            guard fields.count == 4, required.contains(String(fields[3])) else { continue }
            let name = String(fields[3])
            guard result[name] == nil, fields[1] == "MD5", fields[2].count == 32,
                  fields[2].allSatisfy(\.isHexDigit), let size = Int(fields[0]), (9...2_147_483_647).contains(size)
            else { throw LaunchError("gog.corrupt", name) }
            result[name] = Record(size: size, digest: fields[2].lowercased())
        }
        guard result.count == required.count else { throw LaunchError("gog.incompatible") }
        return result
    }

    /// Inno Setup stores a per-file MD5. Match it for transfer integrity, in
    /// addition to the database layout check that is common to all three games.
    private func verify(_ file: URL, expected: Record?) throws {
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink == false, (values.fileSize ?? 0) > 8 else {
            throw LaunchError("gog.corrupt", file.lastPathComponent)
        }
        guard let expected else { return }
        guard values.fileSize == expected.size else { throw LaunchError("gog.corrupt", file.lastPathComponent) }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var checksum = Insecure.MD5()
        while true {
            try Task.checkCancellation()
            let bytes = try autoreleasepool { try handle.read(upToCount: 1024 * 1024) }
            guard let bytes, !bytes.isEmpty else { break }
            checksum.update(data: bytes)
        }
        let digest = checksum.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == expected.digest else { throw LaunchError("gog.corrupt", file.lastPathComponent) }
    }

    private func runHelper(_ arguments: [String], in workspace: URL, output: URL? = nil,
                           progress: (() async -> Void)? = nil) async throws {
        try Task.checkCancellation()
        guard files.isExecutableFile(atPath: helper.path) else { throw LaunchError("error.bundle") }
        let process = Process()
        process.executableURL = helper
        process.currentDirectoryURL = workspace
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "en_US.UTF-8", "TMPDIR": workspace.path]
        var writer: FileHandle?
        if let output {
            try Data().write(to: output, options: .withoutOverwriting)
            writer = try FileHandle(forWritingTo: output)
        }
        defer { try? writer?.close() }
        process.standardOutput = writer ?? FileHandle.nullDevice
        try process.run()
        do {
            while process.isRunning {
                try Task.checkCancellation()
                await progress?()
                try await Task.sleep(for: .milliseconds(250))
            }
        } catch {
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            throw error
        }
        process.waitUntilExit()
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else { throw LaunchError("gog.extractFailed") }
    }

    func install(report: @escaping Update = { _, _ in }) async throws -> URL {
        try Task.checkCancellation()
        guard destination.isFileURL, !Self.exists(destination) else { throw LaunchError("gog.exists") }
        try installer.validateMedia()
        let archives = try installer.archives(language: language)
        let parent = destination.deletingLastPathComponent()
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        let workspace = parent.appending(path: ".openxray-import-\(UUID())", directoryHint: .isDirectory)
        try files.createDirectory(at: workspace, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: workspace) }
        let raw = workspace.appending(path: "raw", directoryHint: .isDirectory)
        let ready = workspace.appending(path: "game", directoryHint: .isDirectory)
        try files.createDirectory(at: raw, withIntermediateDirectories: false)
        try files.createDirectory(at: ready, withIntermediateDirectories: false)

        let records: [String: Record]
        let arguments: [String]
        let required: Int
        await report("gog.reading", nil)
        if installer.game == .cs {
            records = [:]
            required = 5_300_000_000
            arguments = ["-D", "-nr", "-s", "-q", "-k", "skip", "-o", raw.path, installer.source.path]
                + archives.map(\.source)
        } else {
            let listing = workspace.appending(path: "manifest.txt")
            try await runHelper(commonArguments + ["-l", "--list-sizes", "--list-checksums", installer.source.path],
                                in: workspace, output: listing)
            guard let size = try listing.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 8_388_608 else {
                throw LaunchError("gog.incompatible")
            }
            records = try Self.manifest(String(contentsOf: listing, encoding: .utf8), required: Set(archives.map(\.source)))
            required = records.values.reduce(0) { $0 + $1.size }
            arguments = commonArguments + ["-d", raw.path] + archives.flatMap { ["-I", $0.source] } + [installer.source.path]
        }
        if let free = try files.attributesOfFileSystem(forPath: parent.path)[.systemFreeSize] as? NSNumber,
           free.int64Value < required + 256_000_000 {
            throw LaunchError("gog.space", String((required + 1_255_999_999) / 1_000_000_000))
        }

        await report("gog.extracting", 0)
        try await runHelper(arguments, in: workspace) {
            let total = archives.reduce(0.0) { partial, item in
                let size = try? raw.appending(path: item.source).resourceValues(forKeys: [.fileSizeKey]).fileSize
                return partial + Double(size ?? 0)
            }
            await report("gog.extracting", min(0.85, 0.85 * total / Double(required)))
        }

        for (index, archive) in archives.enumerated() {
            try Task.checkCancellation()
            await report(.text("gog.verifying", [String(index + 1), String(archives.count)]),
                         0.85 + 0.15 * Double(index) / Double(archives.count))
            let source = raw.appending(path: archive.source)
            let target = ready.appending(path: archive.target)
            guard source.resolvingSymlinksInPath().path == raw.resolvingSymlinksInPath().appending(path: archive.source).path,
                  files.isReadableFile(atPath: source.path) else {
                throw LaunchError("gog.corrupt", archive.source)
            }
            try verify(source, expected: records[archive.source])
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.moveItem(at: source, to: target)
        }
        _ = try Installation(game: installer.game, root: ready)
        try Task.checkCancellation()
        guard renamex_np(ready.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST { throw LaunchError("gog.exists") }
            throw LaunchError("gog.move")
        }
        return destination
    }
}

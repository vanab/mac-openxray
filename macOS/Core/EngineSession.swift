import Foundation

/// A short-lived working directory avoids passing user paths through X-Ray's
/// space-delimited command line. Only _appdata_ persists between sessions.
struct EngineSession: Sendable {
    enum Mode: String {
        case diagnose = "--diagnose"
        case check = "--check"
        case play = "--play"
        case showFlight = "--show-flight"
    }

    struct Outcome: Sendable {
        let status: Int32
        let summary: LauncherMessage?
    }

    let directory: URL
    let executable: URL
    let arguments: [String]
    let log: URL?
    private let environment: [String: String]
    private let benchmark: Benchmark?
    private let showingFlight: Bool

    init(game: Game, mode: Mode, root: URL?, contents: URL = Bundle.main.bundleURL.appending(path: "Contents"),
         profile: URL? = nil, temporary: URL = .temporaryDirectory, graphics: Graphics = Graphics(),
         benchmark: Benchmark? = nil) throws {
        self.benchmark = benchmark
        showingFlight = mode == .showFlight
        let manager = FileManager.default
        let resources = contents.appending(path: "Resources")
        executable = contents.appending(path: "Helpers/OpenXRay Game.app/Contents/MacOS/xr_3da")
        let gameData = resources.appending(path: "\(game.rawValue)/gamedata")
        guard manager.isExecutableFile(atPath: executable.path),
              manager.isReadableFile(atPath: gameData.appending(path: "shaders/gl/common.h").path),
              manager.isReadableFile(atPath: gameData.appending(path: "\(game.configDirectory)/openxray.ltx").path) else {
            throw LaunchError("error.bundle")
        }

        var files = [String: URL]()
        if mode != .diagnose {
            guard let root else { throw LaunchError("error.selectFolder") }
            files = try Installation(game: game, root: root).archives
        }

        let workspace = temporary.appending(path: "OpenXRay-\(UUID().uuidString)", directoryHint: .isDirectory)
        try manager.createDirectory(at: workspace, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        do {
            try manager.copyItem(at: resources.appending(path: game.fileSystem), to: workspace.appending(path: "fsgame.ltx"))
            let overlay = workspace.appending(path: "gamedata")
            try manager.createSymbolicLink(at: overlay, withDestinationURL: gameData)
            for (path, source) in files {
                let link = workspace.appending(path: path)
                try manager.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
                try manager.createSymbolicLink(at: link, withDestinationURL: source)
            }

            let data = workspace.appending(path: "_appdata_")
            let base = ["-\(game.rawValue)", "-nosplash", "-nointro", "-fsltx", "fsgame.ltx"]
            if let benchmark {
                guard mode == .play, graphics.preset != .custom else {
                    throw LaunchError("error.testPreset")
                }
                try benchmark.prepare(in: data, game: game)
                log = workspace.appending(path: "benchmark.log")
                arguments = base + graphics.arguments + benchmark.arguments
                let display = graphics.display
                let surface = graphics.pixelSize(100, display: display)
                environment = graphics.environment(for: display).merging([
                    "SDL_MAC_BACKGROUND_APP": "1", "ALSOFT_DRIVERS": "null",
                    "OPENXRAY_BENCH_SURFACE": "\(surface.width)x\(surface.height)"
                ]) { _, new in new }
            } else if showingFlight {
                let flight = WindowFlight(game: game)
                try flight.prepare(in: workspace, resources: resources)
                log = workspace.appending(path: "flight.log")
                arguments = flight.arguments
                environment = graphics.environment(for: graphics.display).merging([
                    "ALSOFT_DRIVERS": "null", "OPENXRAY_RENDER_PERCENT": "100"
                ]) { _, value in value }
            } else if mode == .play {
                let saved = profile ?? game.profile
                try manager.createDirectory(at: saved.appending(path: "logs"), withIntermediateDirectories: true)
                try manager.createSymbolicLink(at: data, withDestinationURL: saved)
                let config = saved.appending(path: "user.ltx")
                if !manager.fileExists(atPath: config.path) {
                    let defaults = "vid_mode 1280x720\nvid_window_mode st_opt_windowed\n"
                    try Data(defaults.utf8).write(to: config, options: .withoutOverwriting)
                }
                log = saved.appending(path: "logs/launcher.log")
                arguments = base + graphics.arguments
                environment = graphics.environment(for: graphics.display)
            } else {
                try manager.createDirectory(at: data, withIntermediateDirectories: false)
                log = nil
                arguments = ["-\(game.rawValue)", "-mac_probe", "-silent_error_mode"]
                    + (mode == .check ? ["-check_data"] : [])
                environment = graphics.rendererEnvironment.merging(["SDL_MAC_BACKGROUND_APP": "1"]) { _, value in value }
            }
            directory = workspace
        } catch {
            try? manager.removeItem(at: workspace)
            throw error
        }
    }

    func cleanUp() {
        // FileManager removes the links themselves, never their destinations.
        try? FileManager.default.removeItem(at: directory)
    }

    func run(capture: URL? = nil) async throws -> Outcome {
        defer { cleanUp() }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, value in value }
        process.qualityOfService = .userInitiated
        process.currentDirectoryURL = directory
        var handle: FileHandle?
        if let output = capture ?? log {
            try Data().write(to: output, options: .atomic)
            let writer = try FileHandle(forWritingTo: output)
            process.standardOutput = writer
            process.standardError = writer
            handle = writer
        }
        defer { try? handle?.close() }
        // A save from a different game version may stop loading before the first
        // measured frame. Limit only the lifetime of the private test process.
        let duration = Int(ProcessInfo.processInfo.environment["OPENXRAY_BENCH_SECONDS"] ?? "") ?? 24
        let deadline = min(300, max(5, duration)) + 120
        let watchdog: Task<Void, Error>? = benchmark == nil && !showingFlight ? nil : Task {
            try await Task.sleep(for: .seconds(deadline))
            if process.isRunning { process.terminate() }
        }
        defer { watchdog?.cancel() }
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { child in
                    continuation.resume(returning: child.terminationStatus)
                }
                do {
                    try Task.checkCancellation()
                    try process.run()
                    if benchmark != nil || showingFlight, Task.isCancelled, process.isRunning { process.terminate() }
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if benchmark != nil || showingFlight, process.isRunning { process.terminate() }
        }
        if showingFlight, let destination = capture ?? log {
            try Task.checkCancellation()
            guard status == 0 else { throw LaunchError("error.flightCode", String(status)) }
            return Outcome(status: 0, summary: try WindowFlight.summary(in: directory, log: destination))
        }
        if let benchmark {
            try Task.checkCancellation()
            if let log = capture ?? log, let data = try? Data(contentsOf: log) {
                let output = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
                for line in output where line.hasPrefix("* Mac ") {
                    print(line)
                }
            }
            guard status == 0 else {
                throw LaunchError("error.testCode", String(status))
            }
            return Outcome(status: status, summary: try benchmark.publish(from: directory))
        }
        return Outcome(status: status, summary: nil)
    }
}

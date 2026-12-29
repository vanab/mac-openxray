import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class LauncherModel {
    private let defaults: UserDefaults
    private let locate: (Game, UserDefaults) -> URL?
    var graphics: Graphics {
        didSet { graphics.save(to: defaults) }
    }
    var game: Game
    var language: LauncherLanguage {
        didSet {
            language.save(to: defaults)
            strings = language.current
        }
    }
    private(set) var strings: LauncherStrings

    init(defaults: UserDefaults = .standard,
         locate: @escaping (Game, UserDefaults) -> URL? = { $0.suggestedDirectory(in: $1) }) {
        self.defaults = defaults
        self.locate = locate
        graphics = Graphics(defaults: defaults)
        game = Game(rawValue: defaults.string(forKey: "SelectedGame") ?? "") ?? .cs
        let selection = LauncherLanguage.stored(in: defaults)
        language = selection
        strings = selection.current
        loadGame()
    }

    private(set) var installation: Installation?
    private(set) var issue: LauncherMessage?
    private(set) var status: LauncherMessage?
    private(set) var operation: LauncherMessage?
    private(set) var log: URL?
    private(set) var report: URL?
    private var benchmarkTask: Task<Void, Never>?
    var pendingInstaller: GOGInstaller?
    private var importTask: Task<Void, Never>?
    private(set) var importProgress: Double?

    var busy: Bool { operation != nil }
    var canPlay: Bool { installation != nil && !busy }
    var testing: Bool { benchmarkTask != nil }
    var importing: Bool { importTask != nil }

    func loadGame() {
        defaults.set(game.rawValue, forKey: "SelectedGame")
        installation = nil
        issue = nil
        status = nil
        log = nil
        report = nil
        if let url = locate(game, defaults) {
            select(url)
        }
    }

    func chooseDirectory() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = false
        picker.prompt = strings("folder.select")
        picker.message = strings("folder.message", game.title(strings), game.archiveHint(strings))
        picker.directoryURL = installation?.root ?? URL.homeDirectory
        guard picker.runModal() == .OK, let url = picker.url else { return }
        select(url)
    }

    func select(_ url: URL) {
        guard !busy else { return }
        status = nil
        log = nil
        report = nil
        do {
            let selected = try Installation(game: game, root: url)
            installation = selected
            issue = nil
            defaults.set(selected.root.path, forKey: game.lastDirectoryKey)
        } catch {
            installation = nil
            issue = LauncherMessage(error: error)
        }
    }

    func chooseInstaller() {
        guard !busy else { return }
        let picker = NSOpenPanel()
        picker.title = strings("gog.title")
        picker.message = strings(game == .cs ? "gog.pickCS" : "gog.pick", game.title(strings))
        picker.prompt = strings("folder.select")
        picker.canChooseDirectories = false
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = false
        let extensions = game == .cs ? ["exe", "bin"] : ["exe"]
        picker.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        if picker.runModal() == .OK, let file = picker.url { prepareImport(file) }
    }

    func prepareImport(_ file: URL) {
        guard !busy else { return }
        issue = nil
        status = nil
        do {
            pendingInstaller = try GOGInstaller(game: game, file: file)
        } catch {
            issue = LauncherMessage(error: error)
        }
    }

    func startImport(_ installer: GOGInstaller, language: GOGContentLanguage, destination: URL) {
        guard !busy, installer.game == game else { return }
        issue = nil
        status = nil
        operation = "gog.reading"
        let request = GOGImport(installer: installer, language: language, destination: destination)
        importTask = Task {
            defer {
                importTask = nil
                operation = nil
                importProgress = nil
            }
            do {
                let url = try await request.install { message, fraction in
                    self.operation = message
                    self.importProgress = fraction
                }
                operation = nil
                select(url)
                if installation != nil { status = "gog.done" }
            } catch is CancellationError {
                status = "gog.stopped"
            } catch {
                issue = LauncherMessage(error: error)
            }
        }
    }

    func stopImport() {
        importTask?.cancel()
    }

    func check() {
        perform(installation == nil ? .diagnose : .check)
    }

    func play() {
        guard canPlay else { return }
        perform(.play)
    }

    func showFlight() {
        guard canPlay else { return }
        perform(.showFlight)
    }

    func runBenchmark(sun: Bool) {
        guard canPlay, graphics.preset != .custom else { return }
        let panel = NSOpenPanel()
        panel.title = strings(sun ? "test.sunTitle" : "test.panoramaTitle")
        panel.message = strings("test.message", game.title(strings))
        panel.prompt = strings("test.start")
        panel.directoryURL = game.profile.appending(path: "savedgames")
        if let type = UTType(filenameExtension: game.saveExtension) { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let save = panel.url else { return }
        let folder = game.profile.appending(path: "benchmarks")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let date = Date().ISO8601Format().replacingOccurrences(of: ":", with: "-")
            let name = (sun ? "sun-" : "panorama-") + date + ".csv"
            perform(.play, benchmark: Benchmark(save: save, csv: folder.appending(path: name), sun: sun))
        } catch {
            issue = LauncherMessage(error: error)
        }
    }

    func stopBenchmark() {
        benchmarkTask?.cancel()
    }

    private func perform(_ mode: EngineSession.Mode, benchmark: Benchmark? = nil) {
        guard !busy else { return }
        let playing = mode == .play && benchmark == nil
        operation = benchmark != nil ? "test.running" : playing ? "status.playing" : "status.checking"
        if mode == .showFlight { operation = "flight.running" }
        issue = nil
        status = nil
        log = nil
        report = nil
        let task = Task {
            defer {
                operation = nil
                benchmarkTask = nil
                if playing {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.unhide(nil)
                    NSApp.activate()
                }
            }
            do {
                let logDirectory = game.profile.appending(path: "logs")
                try FileManager.default.createDirectory(at: logDirectory, withIntermediateDirectories: true)
                let session = try EngineSession(game: game, mode: mode, root: installation?.root,
                                                graphics: graphics, benchmark: benchmark)
                if mode == .showFlight {
                    log = logDirectory.appending(path: "flight.log")
                } else if benchmark == nil {
                    log = session.log ?? logDirectory.appending(path: "diagnostics.log")
                }
                if playing {
                    NSApp.hide(nil)
                    NSApp.setActivationPolicy(.accessory)
                }
                let result = try await session.run(capture: log)
                if let summary = result.summary {
                    status = summary
                    report = benchmark?.csv
                } else if result.status == 72 && graphics.renderer == .metal {
                    issue = "error.metal"
                } else if result.status != 0 {
                    issue = .text("error.engineCode", [String(result.status)])
                } else if mode == .check {
                    status = "status.checked"
                } else if mode == .diagnose {
                    status = .text("status.diagnosed", [graphics.renderer.title])
                }
            } catch is CancellationError {
                status = "test.stopped"
            } catch {
                issue = LauncherMessage(error: error)
            }
        }
        if benchmark != nil { benchmarkTask = task }
    }

    func showProfile() {
        do {
            try FileManager.default.createDirectory(at: game.profile, withIntermediateDirectories: true)
            NSWorkspace.shared.open(game.profile)
        } catch {
            issue = LauncherMessage(error: error)
        }
    }

    func showLog() {
        if let file = report ?? log { NSWorkspace.shared.activateFileViewerSelecting([file]) }
    }
}

import Foundation

struct TestFailure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

@main
struct CoreTests {
    static func main() async throws {
        let fm = FileManager.default
        let root = URL.temporaryDirectory.appending(path: "Проверка OpenXRay \(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let suite = "local.openxray.tests.\(UUID())"
        guard let store = UserDefaults(suiteName: suite) else { throw TestFailure("UserDefaults unavailable") }
        defer { store.removePersistentDomain(forName: suite) }

        var checks = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ description: String) throws {
            guard try condition() else { throw TestFailure(description) }
            checks += 1
        }
        func rejected(_ description: String, _ action: () throws -> Void) throws {
            do { try action() } catch {
                checks += 1
                return
            }
            throw TestFailure(description)
        }
        func write(_ file: URL, data: Data = Data([0x61])) throws {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        func sessions() throws -> [String] {
            try fm.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("OpenXRay-") }
        }
        let game = root.appending(path: "Чистое небо [GOG]")
        let level = game.appending(path: "Levels/LEVELS.DB0")
        let resource = game.appending(path: "resources/resources.db0")
        let payload = Data([0,0,0,0,1,0,0,0,0x61,1,0,0,128,1,0,0,0,0x62])
        try rejected("Missing directory") { _ = try Installation(game: .cs, root: game) }
        try write(level, data: payload)
        try rejected("Missing resources") { _ = try Installation(game: .cs, root: game) }
        for bad in [Data(), Data(payload.dropLast()), Data(payload.prefix(9)), Data(payload + [1]), Data(repeating: 255, count: 16)] {
            try write(resource, data: bad)
            try rejected("Invalid chunk layout") { _ = try Installation(game: .cs, root: game) }
        }
        try write(resource, data: payload)
        try write(game.appending(path: "resources/Thumbs.db"))
        try write(game.appending(path: "gamedata/scripts/ignored.script"))
        try write(game.appending(path: "bin/xrGame.dll"))
        try write(game.appending(path: "STALKER-CS.exe"))
        let files = try Installation(game: .cs, root: game).archives
        try check(Set(files.keys) == ["levels/levels.db0","resources/resources.db0"], "Unexpected symlinks")
        try rejected("Wrong title") { _ = try Installation(game: .cop, root: game) }
        let enhanced = game.appending(path: "fsgame_cs.ltx")
        try write(enhanced)
        try rejected("Enhanced Edition accepted") { _ = try Installation(game: .cs, root: game) }
        try fm.removeItem(at: enhanced)
        let soc = game.appending(path: "gamedata.db0")
        try write(soc)
        try rejected("Shadow of Chernobyl accepted") { _ = try Installation(game: .cs, root: game) }
        try fm.removeItem(at: soc)

        let contents = root.appending(path: "OpenXRay.app/Contents")
        let helper = contents.appending(path: "Helpers/OpenXRay Game.app/Contents/MacOS/xr_3da")
        try fm.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: helper, withDestinationURL: URL(filePath: "/usr/bin/true"))
        try write(contents.appending(path: "Resources/cs/gamedata/shaders/gl/common.h"))
        try write(contents.appending(path: "Resources/cs/gamedata/configs/openxray.ltx"))
        let profile = root.appending(path: "Мой профиль")
        let config = profile.appending(path: "user.ltx")
        let save = profile.appending(path: "savedgames/Старая ферма.sav")
        let csv = root.appending(path: "Кадры игры.csv")
        let inputData = Data(repeating: 0xff, count: 32)
        try write(save, data: inputData)
        var graphics = Graphics(defaults: store)
        try check(LauncherLanguage.stored(in: store) == .system, "New installation should follow macOS")
        try check(LauncherLanguage.system.resolved(preferences: ["es", "uk-UA", "de"]) == .uk, "Language priority")
        try check(LauncherLanguage.system.resolved(preferences: ["ja-JP", "zh-CN"]) == .en, "English fallback")
        let beforeLanguage = graphics.environment(for: graphics.display)
        let error = LaunchError("error.otherGame", game: .cs)
        let issue = LauncherMessage(error: error)
        for (language, title, play) in [(LauncherLanguage.ru, "Чистое небо", "Играть"),
                                        (.uk, "Чисте небо", "Грати"), (.de, "Clear Sky", "Spielen"), (.pl, "Czyste Niebo", "Graj"), (.en, "Clear Sky", "Play")] {
            language.save(to: store)
            let strings = LauncherLanguage.stored(in: store).current
            try check(strings("actions.play") == play && Game.cs.title(strings) == title, "Cannot switch launcher language")
            try check(issue.localized(strings).contains(title), "Existing error did not change language")
            try check(strings("error.archive", "%1$@.db").contains("%1$@.db"), "Unexpected format expansion")
            try check(!strings("folder.message", title, Game.cs.archiveHint(strings)).contains("%"), "Unresolved format")
            try check(Graphics(defaults: store).environment(for: graphics.display) == beforeLanguage, "Language changed graphics")
        }
        store.set("invalid", forKey: LauncherLanguage.key)
        try check(LauncherLanguage.stored(in: store) == .system, "Recover from unknown language")
        try check(LauncherMessage.flight(42.5).localized(LauncherLanguage.de.current).contains("42,5"), "Decimal separator")
        try check(GameRenderer.preferred(nil, supported: true) == .metal, "New Metal installation")
        try check(GameRenderer.preferred("openGL", supported: true) == .openGL, "OpenGL fallback was lost")
        try check(GameRenderer.preferred("metal", supported: false) == .openGL, "Unsupported Metal selection")
        try check(GameRenderer.preferred("unknown", supported: true) == .openGL, "Invalid renderer preference")
        var rendererTest = graphics
        rendererTest.renderer = .metal
        try check(rendererTest.rendererEnvironment == ["OPENXRAY_METAL": "1", "OPENXRAY_TESSELLATION": "1"], "Metal defaults")
        try rendererTest.applyOverrides(["OPENXRAY_TESSELLATION": "0"])
        try check(rendererTest.rendererEnvironment["OPENXRAY_TESSELLATION"] == "0", "Tessellation switch ignored")
        rendererTest.tessellation = true
        try rendererTest.applyOverrides(["OPENXRAY_METAL": "0"])
        try check(rendererTest.rendererEnvironment["OPENXRAY_TESSELLATION"] == "0", "OpenGL requested Metal patches")
        try check(rendererTest.tessellation && rendererTest.renderer == .openGL, "Renderer changed the Metal preference")
        try rejected("Invalid Metal setting") { try rendererTest.applyOverrides(["OPENXRAY_METAL": "maybe"]) }
        rendererTest.save(to: store)
        let restored = Graphics(defaults: store)
        try check(restored.renderer == .openGL && restored.tessellation, "Lost renderer preference")
        graphics.save(to: store)
        func session(_ mode: EngineSession.Mode, _ benchmark: Benchmark? = nil) throws -> EngineSession {
            try EngineSession(game: .cs, mode: mode, root: mode == .diagnose ? nil : game,
                              contents: contents, profile: profile, temporary: root, graphics: graphics, benchmark: benchmark)
        }
        try rejected("Missing fsgame") { _ = try session(.play) }
        try check(try sessions().isEmpty, "Workspace remained after initialization failure")
        try write(contents.appending(path: "Resources/fsgame.ltx"))
        try check(Game.allCases == [.soc, .cs, .cop], "Game selector order")
        try check(Set(Game.allCases.map(\.profile)).count == 3, "Profile overlap")
        try check(Set(Game.allCases.map(\.lastDirectoryKey)).count == 3, "Folder preference overlap")
        let cordon = root.appending(path: "Тень Чернобыля 1.0006")
        for suffix in "0123456789abc" {
            try write(cordon.appending(path: "GAMEDATA.DB\(suffix)"), data: payload)
        }
        let finalPatch = cordon.appending(path: "gamedata.dbd")
        try rejected("Missing 1.0006 patch") { _ = try Installation(game: .soc, root: cordon) }
        try write(finalPatch, data: Data(payload.dropLast()))
        try rejected("Truncated 1.0006 patch") { _ = try Installation(game: .soc, root: cordon) }
        try write(finalPatch, data: payload)
        for extra in ["gamedata.dbz", "gamedata.db10", "gamedata/config/system.ltx", "resources/mod.db", "XR_3DA.exe"] {
            try write(cordon.appending(path: extra))
        }
        let list = try Installation(game: .soc, root: cordon).archives
        try check(Set(list.keys) == Set("0123456789abcd".map { "gamedata.db\($0)" }), "Unexpected SoC archives")
        try rejected("SoC accepted as CoP") { _ = try Installation(game: .cop, root: cordon) }
        try rejected("CS accepted as SoC") { _ = try Installation(game: .soc, root: game) }
        let zaton = root.appending(path: "Зов Припяти 1.6.02")
        for path in ["levels/levels.db0", "resources/configs.db", "localization/xrussian.db", "patches/xpatch_02.db"] {
            try write(zaton.appending(path: path), data: payload)
        }
        try write(zaton.appending(path: "Stalker-COP.exe"))
        try rejected("CoP accepted as CS") { _ = try Installation(game: .cs, root: zaton) }
        try check(try Installation(game: .cop, root: zaton).archives.count == 4, "CoP localization/patches")
        let socFS = Data("$game_config$ = true | false | $game_data$ | config".utf8)
        try write(contents.appending(path: "Resources/soc/fsgame.ltx"), data: socFS)
        for path in ["soc/gamedata/config/openxray.ltx", "cop/gamedata/configs/openxray.ltx",
                     "soc/gamedata/shaders/gl/common.h", "cop/gamedata/shaders/gl/common.h"] {
            try write(contents.appending(path: "Resources/\(path)"))
        }
        for (title, base, archive) in [(Game.soc, cordon, "gamedata.db0"), (.cop, zaton, "localization/xrussian.db")] {
            let probe = try EngineSession(game: title, mode: .check, root: base, contents: contents,
                                          temporary: root, graphics: graphics)
            defer { probe.cleanUp() }
            try check(probe.arguments.first == "-\(title.rawValue)", "Engine game flag")
            try check(try Data(contentsOf: probe.directory.appending(path: archive)) == payload, "Archive mount")
            let fs = try Data(contentsOf: probe.directory.appending(path: "fsgame.ltx"))
            try check(fs == (title == .soc ? socFS : Data([0x61])), "Wrong config directory")
            try check(!fm.fileExists(atPath: probe.directory.appending(path: "gamedata.dbz").path), "Mounted an unrelated mod")
        }
        let copSave = root.appending(path: "Рыжий лес ёж.scop")
        try write(copSave, data: inputData)
        for (title, source, ext) in [(Game.soc, save, "sav"), (.cop, copSave, "scop")] {
            let data = root.appending(path: "bench/\(title.rawValue)")
            try rejected("Wrong game save extension") {
                try Benchmark(save: title == .soc ? copSave : save, csv: csv, sun: false).prepare(in: data, game: title)
            }
            try Benchmark(save: source, csv: csv, sun: false).prepare(in: data, game: title)
            let copy = data.appending(path: "savedgames/benchmark.\(ext)")
            try check(try Data(contentsOf: copy) == inputData, "Wrong benchmark save name")
        }
        let probe = try session(.diagnose)
        try check(!probe.arguments.contains("-check_data") && probe.arguments.contains("-mac_probe"), "Probe flags")
        let result = try await probe.run()
        try check(result.status == 0 && result.summary == nil, "Failed to start child")
        try check(try sessions().isEmpty, "Temporary files remained after child exit")
        for (title, base) in [(Game.soc, cordon), (.cs, game), (.cop, zaton)] {
            let plan = try Data(contentsOf: URL(filePath: "Flights/Window/\(title.rawValue).txt"))
            let route = contents.appending(path: "Resources/\(title.rawValue)/flight.txt")
            try write(route, data: plan)
            let show = try EngineSession(game: title, mode: .showFlight, root: base, contents: contents,
                                         profile: profile, temporary: root, graphics: graphics)
            defer { show.cleanUp() }
            let flags = Set(show.arguments)
            try check(flags.isSuperset(of: ["-mac_showflight", "-mac_window", "-i", "-no_gamepad", "-mac_flight",
                                            "-mac_counter", "-mac_extreme", "-mac_uncapped", "-mac_far"]),
                      "Windowed flight settings")
            try check(!flags.contains("-mac_bench") && show.arguments.last ==
                        "server(\(WindowFlight(game: title).level)/single) client(localhost)", "Incorrect flight mode")
            try check(try Data(contentsOf: show.directory.appending(path: "flight.txt")) == plan, "Route changed")
            let data = show.directory.appending(path: "_appdata_")
            try check(data.resolvingSymlinksInPath() != profile.resolvingSymlinksInPath(), "Show used real saves")
            let settings = try String(contentsOf: data.appending(path: "user.ltx"), encoding: .utf8)
            try check(settings.contains("vid_window_mode st_opt_windowed") && settings.contains("vid_mode 1280x720"),
                      "Personal display settings leaked into flight")
        }
        let flightLog = root.appending(path: "flight.log")
        let frames = root.appending(path: "flight.csv")
        try write(flightLog, data: Data("early exit".utf8))
        try check(try WindowFlight.summary(in: root, log: flightLog) == "flight.stopped", "Aborted flight reported FPS")
        let windowReport = "* Mac visible flight display 0, fullscreen 0, focus 1\n"
        let finish = "* Mac show finished. 1280x720, hidden 0, focus 1, grabbed 0\n"
        let header = "shot,clock_ms,frame,update\n"
        let rows = (0..<4).map { String(repeating: "\($0),1,10.0,2\n", count: 900) }.joined()
        try write(flightLog, data: Data((windowReport + finish).utf8))
        try write(frames, data: Data((header + rows).utf8))
        try check(try WindowFlight.summary(in: root, log: flightLog).localized(LauncherLanguage.en.current).contains("100.0 FPS"), "Incorrect flight mean")
        try write(flightLog, data: Data((windowReport + finish.replacingOccurrences(of: "grabbed 0", with: "grabbed 1")).utf8))
        try rejected("Mouse capture passed") { _ = try WindowFlight.summary(in: root, log: flightLog) }
        try write(flightLog, data: Data((windowReport + finish).utf8))
        try write(frames, data: Data((header + "0,1,16,1\n").utf8))
        try rejected("Partial CSV reported FPS") { _ = try WindowFlight.summary(in: root, log: flightLog) }
        let checkData = try session(.check)
        try check(checkData.arguments.contains("-check_data"), "Content verification skipped")
        try check(!fm.fileExists(atPath: config.path), "Diagnostics touched real settings")
        checkData.cleanUp()
        try check(graphics.preset == .maximum && graphics.screen == .internalDisplay, "Incorrect launch preset")
        try check(graphics.sunShafts && graphics.grassShadows && graphics.distance == .far, "Lighting preset")
        try check(graphics.arguments.contains("-mac_far"), "Missing maximum lighting distance")
        let retina = Graphics.Display(origin: CGPoint(x: 180, y: 1080), size: CGSize(width: 1512, height: 982), isRetina: true)
        try check(graphics.pixelSize(100, display: retina) == (3024, 1964), "Retina surface size")
        try check(graphics.pixelSize(75, display: retina) == (2268, 1474), "Retina scaled resolution")
        try check(graphics.environment(for: retina)["OPENXRAY_DISPLAY_ORIGIN"] == "180,1080", "Internal display selection")
        var window = graphics
        window.screen = .window
        try check(window.pixelSize(75, display: retina) == (1920, 1080), "Window on Retina")
        try check(window.arguments.contains("-mac_window"), "Window mode missing")
        let display = Graphics.Display(origin: .zero, size: CGSize(width: 1920, height: 1080), isRetina: false)
        try check(graphics.pixelSize(100, display: display) == (1920, 1080), "Standard display size")
        try check(window.resolution(100, display: display) == "1280 × 720", "Standard window")
        var uhd = window
        let previousScale = uhd.scale
        uhd.selectedResolution = .fixed4K
        try check(uhd.environment(for: retina)["OPENXRAY_FIXED_4K"] == "1", "Fixed UHD on Retina")
        try check(uhd.environment(for: display)["OPENXRAY_FIXED_4K"] == "1", "Fixed UHD on standard display")
        uhd.save(to: store)
        let savedUHD = Graphics(defaults: store)
        try check(savedUHD.selectedResolution == .fixed4K && savedUHD.scale == previousScale, "UHD lost stored scale")
        uhd.selectedResolution = .scaled(85)
        try check(uhd.environment(for: display)["OPENXRAY_FIXED_4K"] == "0" && uhd.scale == 85, "Leaving UHD")
        graphics.save(to: store)
        store.set(900, forKey: "Scale")
        try check(Graphics(defaults: store).scale == Graphics.defaultScale, "Invalid resolution accepted")
        try check(graphics.arguments.contains("-mac_shafts") && graphics.arguments.contains("-mac_grass"), "Missing lighting options")
        let play = try session(.play)
        let link = play.directory.appending(path: "levels/levels.db0")
        try check(try Data(contentsOf: link) == payload, "Game archives not accessible")
        try check(!fm.fileExists(atPath: play.directory.appending(path: "bin").path), "Unexpected Windows files")
        try check(fm.fileExists(atPath: config.path), "Initial configuration missing")
        try check(play.arguments.allSatisfy { !$0.contains(root.path) }, "User path leaked to command line")
        try check(!play.arguments.contains("-mac_uncapped"), "The 60 FPS preset was ignored")
        play.cleanUp()
        try check(try Data(contentsOf: save) == inputData && Data(contentsOf: level) == payload, "Cleanup followed symlinks")
        let cappedEnvironment = graphics.environment(for: retina)
        graphics.preset = .uncapped
        graphics.save(to: store)
        graphics = Graphics(defaults: store)
        let unlocked = try session(.play)
        try check(graphics.preset == .uncapped && graphics.scale == 75, "Lost the selected FPS or render scale")
        try check(graphics.environment(for: retina) == cappedEnvironment, "Uncapping changed the display")
        try check(unlocked.arguments.filter { $0 == "-mac_uncapped" }.count == 1, "Missing uncapped gameplay")
        try check(unlocked.arguments.filter { $0 != "-mac_uncapped" } == play.arguments, "Uncapping changed quality")
        unlocked.cleanUp()
        let settings = Data("rs_vis_distance 1.25\n".utf8)
        try write(config, data: settings)
        graphics.preset = .custom
        graphics.scale = 85
        graphics.distance = .far
        graphics.showFPS = true
        graphics.sunShafts = false
        graphics.save(to: store)
        try check(Graphics(defaults: store) == graphics, "Settings did not persist")
        let custom = try session(.play)
        try check(!custom.arguments.contains("-mac_extreme") && !custom.arguments.contains("-mac_far"), "Overrode custom preset")
        try check(custom.arguments.contains("-mac_counter"), "FPS counter flag")
        custom.cleanUp()
        try check(try Data(contentsOf: config) == settings, "Overwrote existing user.ltx")
        let benchmark = Benchmark(save: save, csv: csv, sun: true)
        try rejected("Benchmark with manual graphics accepted") { _ = try session(.play, benchmark) }
        graphics.preset = .uncapped
        try rejected("Benchmark with a probe accepted") { _ = try session(.diagnose, benchmark) }
        let invalidSave = root.appending(path: "Повреждённое сохранение.sav")
        try write(invalidSave, data: Data(repeating: 0, count: 32))
        try rejected("Invalid save accepted") {
            _ = try session(.play, Benchmark(save: invalidSave, csv: csv, sun: false))
        }
        let orbit = try session(.play, Benchmark(save: save, csv: csv, sun: false))
        try check(orbit.arguments.contains("-mac_bench") && !orbit.arguments.contains("-mac_bench_sun"), "Wrong camera path")
        try check(["-nosplash", "-silent_error_mode", "-no_gamepad", "-i"].allSatisfy(orbit.arguments.contains), "Missing background safety options")
        orbit.cleanUp()
        let test = try session(.play, benchmark)
        let copy = test.directory.appending(path: "_appdata_/savedgames/benchmark.sav")
        try check(try Data(contentsOf: copy) == inputData, "Benchmark save not copied")
        try write(copy)
        try check(try Data(contentsOf: save) == inputData, "Benchmark wrote to original save")
        try check(test.arguments.contains("-mac_bench") && test.arguments.contains("-mac_bench_sun"), "Missing hidden test mode")
        try check(test.arguments.contains("-mac_noshafts") && test.arguments.contains("-mac_uncapped"), "Test options")
        try check(test.arguments.last == "server(benchmark/single/alife/load) client(localhost)", "Test command order")
        let testReport = test.directory.appending(path: "frames.csv")
        for invalid in ["0,0,0", "16,,15", "NaN,1,2", "16,3,-5", "17,1", "16,2,broken"] {
            try write(testReport, data: Data("frame,update,render\n\(invalid)\n".utf8))
            try rejected("Invalid metrics") { _ = try benchmark.publish(from: test.directory) }
        }
        let sample = Data("frame,update,render\n10,1,9\n15,2,13\n25,3,22\n".utf8)
        try write(testReport, data: sample)
        try check(try benchmark.publish(from: test.directory).localized(LauncherLanguage.en.current).contains("60.00 FPS"), "Wrong mean FPS")
        test.cleanUp()
        try check(try Data(contentsOf: csv) == sample, "Missing CSV")
        try rejected("Existing report overwritten") { _ = try session(.play, benchmark) }
        try check(try Data(contentsOf: config) == settings, "Benchmark overwrote settings")
        let cancelledCSV = root.appending(path: "Остановленный тест.csv")
        let cancel = try session(.play, Benchmark(save: save, csv: cancelledCSV, sun: false))
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await cancel.run()
        }
        do {
            _ = try await cancelled.value
            throw TestFailure("Cancelled benchmark succeeded")
        } catch is CancellationError { checks += 1 }
        try check(!fm.fileExists(atPath: cancelledCSV.path), "Cancelled test created a report")
        // Test the launcher-to-helper boundary without initializing a display.
        try fm.removeItem(at: helper)
        let mock = """
        #!/bin/sh
        set -eu
        test "$SDL_MAC_BACKGROUND_APP" = 1
        test "$ALSOFT_DRIVERS" = null
        test -n "$OPENXRAY_BENCH_SURFACE"
        test -n "$OPENXRAY_RENDER_PERCENT"
        test -s _appdata_/savedgames/benchmark.sav
        echo 'frame,update,render' > frames.csv
        echo '16.5,1,15.5' >> frames.csv
        echo '17,2,15' >> frames.csv
        echo '16.5,1.5,15' >> frames.csv

        """
        try write(helper, data: Data(mock.utf8))
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let completedCSV = root.appending(path: "Фоновый тест.csv")
        let completed = try session(.play, Benchmark(save: save, csv: completedCSV, sun: true))
        let report = try await completed.run()
        try check(report.status == 0 && report.summary?.localized(LauncherLanguage.en.current).contains("60.00 FPS") == true, "Background test failed")
        try check(try String(contentsOf: completedCSV, encoding: .utf8).hasPrefix("frame,update,render"), "No benchmark CSV")
        // Exercise the Stop button's cancellation path after a process has
        // started and written frames, without initializing SDL or a window.
        let runningHelper = mock + "\necho ready > started\nexec /bin/sleep 15\n"
        try write(helper, data: Data(runningHelper.utf8))
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let running = try session(.play, Benchmark(save: save, csv: cancelledCSV, sun: true))
        let marker = running.directory.appending(path: "started")
        let task = Task { try await running.run() }
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(10)
        while !fm.fileExists(atPath: marker.path) && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let started = fm.fileExists(atPath: marker.path)
        let stop = clock.now
        task.cancel()
        do {
            _ = try await task.value
            throw TestFailure("Running benchmark ignored cancellation")
        } catch is CancellationError { checks += 1 }
        try check(started, "Test helper never started")
        try check(stop.duration(to: clock.now) < .seconds(5), "Stopping did not terminate the child promptly")
        try check(!fm.fileExists(atPath: cancelledCSV.path), "Interrupted benchmark published partial results")
        try check(try Data(contentsOf: save) == inputData && Data(contentsOf: config) == settings, "User data changed")
        try check(try sessions().isEmpty, "Temporary session leak")
        print("OK · \(checks) checks")
    }
}

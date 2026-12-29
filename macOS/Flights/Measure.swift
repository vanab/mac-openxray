import CoreGraphics
import Foundation

/// Measure one pass in a private session. Fullscreen requires an explicit flag.
/// A save selects the 12-second panorama. Omit it for the four bundled camera shots.
@main
enum Measure {
    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ text: String) { description = text }
    }

    static func main() {
        do {
            try measure(Array(CommandLine.arguments.dropFirst()))
        } catch {
            FileHandle.standardError.write(Data("Measurement failed. \(error)\n".utf8))
            exit(1)
        }
    }

    static func measure(_ arguments: [String]) throws {
        let visible = arguments.first == "--fullscreen"
        let offscreen = arguments.first == "--offscreen"
        let args = Array(arguments.dropFirst(visible ? 1 : 2))
        let sizes = ["1080": "1920x1080", "1440": "2560x1440", "2160": "3840x2160"]
        guard visible || offscreen, (6...7).contains(args.count), let game = Game(rawValue: args[1]),
              ["metal", "metal-no-tess", "opengl"].contains(args[3]), let size = sizes[args[4]] else {
            throw Failure("""
            Usage: measure (--fullscreen | --offscreen FlightBench) OpenXRay.app soc|cs|cop GAME_FOLDER \
            metal|metal-no-tess|opengl 1080|1440|2160 OUTPUT.csv [SAVE]
            Fullscreen uses fixed 4K on the built-in or main display. Press Esc to stop.
            Offscreen requires the separate FlightBench directory from make flights.
            """)
        }
        let contents = URL(filePath: args[0], directoryHint: .isDirectory).appending(path: "Contents")
        let root = URL(filePath: args[2], directoryHint: .isDirectory)
        let output = URL(filePath: args[5])
        let fm = FileManager.default
        guard output.pathExtension.lowercased() == "csv", !fm.fileExists(atPath: output.path),
              fm.isWritableFile(atPath: output.deletingLastPathComponent().path) else {
            throw Failure("Choose a new .csv file in a writable directory.")
        }
        let flight = args.count == 6
        if visible && args[4] != "2160" { throw Failure("Use 2160 for fixed 4K in fullscreen.") }
        let metal = args[3] != "opengl"
        // Let the session create the disposable profile and install the flight
        // plan once. Only the process below decides which runtime to execute.
        let session = try EngineSession(game: game, mode: flight ? .showFlight : .check, root: root, contents: contents)
        defer { session.cleanUp() }
        let folder = session.directory
        let data = folder.appending(path: "_appdata_")
        let mode = visible ? (flight ? "-mac_showflight" : "-mac_showbench") : "-mac_bench"
        // Use the app for resources and visible sessions only. Require an explicit
        // developer runtime for offscreen runs, never fall back to launching the app.
        let engine = visible ? session.executable :
            URL(filePath: arguments[1], directoryHint: .isDirectory).appending(path: "runtime/MacOS/xr_3da")
        guard fm.isExecutableFile(atPath: engine.path),
              try Data(contentsOf: engine, options: .mappedIfSafe).range(of: Data(mode.utf8)) != nil else {
            throw Failure(visible ? "Build the macOS app first." : "Run make flights and supply its FlightBench directory.")
        }
        var flags = ["-\(game.rawValue)", "-nosplash", "-nointro", "-no_gamepad", "-i", "-silent_error_mode",
                     "-force_flushlog", mode, "-fsltx", "fsgame.ltx", "-mac_extreme", "-mac_uncapped",
                     "-mac_far", "-mac_grass", "-mac_shafts", "-mac_nocounter"]
        if flight {
            let level = WindowFlight(game: game).level
            flags += ["-mac_flight", "-start", "server(\(level)/single) client(localhost)"]
        } else {
            try CampaignSave.prepare(URL(filePath: args[6]), in: data, game: game)
            flags += ["-start", "server(benchmark/single/alife/load) client(localhost)"]
        }
        let settings = """
        rs_always_active on
        rs_v_sync off
        snd_volume_eff 0
        snd_volume_music 0
        keypress_on_start 0
        vid_mode \(size)
        vid_window_mode st_opt_windowed
        rs_fps off

        """
        try Data(settings.utf8).write(to: data.appending(path: "user.ltx"), options: .atomic)

        let process = Process()
        process.executableURL = engine
        process.currentDirectoryURL = folder
        process.arguments = flags
        let excluded = ["OPENXRAY_", "ALSOFT_", "SDL_", "XR_", "DYLD_"]
        let inherited = ProcessInfo.processInfo.environment.filter { key, _ in
            !excluded.contains(where: key.hasPrefix)
        }
        var env = inherited.merging([
            "ALSOFT_DRIVERS": "null", "OPENXRAY_RENDER_PERCENT": "100",
            "OPENXRAY_FIXED_4K": args[4] == "2160" ? "1" : "0", "OPENXRAY_METAL": metal ? "1" : "0",
            "OPENXRAY_TESSELLATION": args[3] == "metal" ? "1" : "0"
        ]) { _, value in value }
        if visible {
            let origin = CGDisplayBounds(Graphics.Display.builtIn ?? CGMainDisplayID()).origin
            env["OPENXRAY_DISPLAY_ORIGIN"] = "\(Int(origin.x)),\(Int(origin.y))"
        } else {
            env["SDL_MAC_BACKGROUND_APP"] = "1"
            env["OPENXRAY_BENCH_SECONDS"] = "12"
            env["OPENXRAY_BENCH_SURFACE"] = size
        }
        process.environment = env
        let logURL = folder.appending(path: "measure.log")
        try Data().write(to: logURL, options: .withoutOverwriting)
        let writer = try FileHandle(forWritingTo: logURL)
        defer { try? writer.close() }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = writer
        process.standardError = writer
        try process.run()
        print("Engine PID \(process.processIdentifier)")
        let deadline = DispatchTime.now() + .seconds(180)
        while process.isRunning && DispatchTime.now() < deadline { Thread.sleep(forTimeInterval: 0.25) }
        if process.isRunning { process.terminate() }
        process.waitUntilExit()

        let log = String(decoding: try Data(contentsOf: logURL), as: UTF8.self)
        let confirmed = visible
            ? log.contains("fullscreen 1, focus 1") && log.contains("Mac show finished. \(size), hidden 0, focus 1, grabbed 0")
            : log.contains("Mac offscreen surface \(size)") && log.contains("Mac benchmark finished. \(size) offscreen, hidden 1, focus 0, grabbed 0")
        for line in log.split(whereSeparator: \.isNewline) where
            line.hasPrefix("Selected renderer:") || line.hasPrefix("* Mac render resolution ") ||
            line.hasPrefix("* Mac display ") || line.hasPrefix("* Mac visible ") ||
            line.hasPrefix("* Mac show finished.") || line.hasPrefix("* Mac sky ") {
            print(line)
        }
        guard confirmed, process.terminationStatus == 0, !log.contains("FATAL ERROR"), !log.contains("Metal GPU failure"),
              log.contains("Selected renderer: renderer_r\(metal ? 4 : 3)"),
              log.contains("Mac render resolution \(size)") else {
            throw Failure("Run stopped or the engine could not confirm the display, resolution and renderer (status \(process.terminationStatus)).")
        }
        let bytes = try Data(contentsOf: folder.appending(path: flight ? "flight.csv" : "frames.csv"))
        let stats = try metrics(bytes, flight: flight)
        try bytes.write(to: output, options: .withoutOverwriting)
        let fps = Double(stats.frames) * 1000 / stats.ms
        print("\(game.rawValue)  \(size)  \(args[3])  \(flight ? "flight" : "panorama")")
        print(String(format: "%d frames in %.4f s  %.1f AVG FPS", stats.frames, stats.ms / 1000, fps))
    }

    static func metrics(_ bytes: Data, flight: Bool) throws -> (frames: Int, ms: Double) {
        let lines = String(decoding: bytes, as: UTF8.self).split(whereSeparator: \.isNewline)
        guard let header = lines.first,
              flight ? header.hasPrefix("shot,clock_ms,frame,update,render,") : header == "frame,update,render"
        else { throw Failure("Unknown frame report.") }
        let count = header.split(separator: ",").count
        var times = Array(repeating: 0.0, count: flight ? 4 : 1)
        for line in lines.dropFirst() {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            let start = flight ? 2 : 0
            guard fields.count == count, let index = flight ? Int(fields[0]) : 0,
                  times.indices.contains(index),
                  let interval = Double(fields[start]), interval.isFinite, interval > 0,
                  let update = Double(fields[start + 1]), update.isFinite, update >= 0,
                  let render = Double(fields[start + 2]), render.isFinite, render >= 0
            else { throw Failure("Invalid frame record.") }
            times[index] += interval
        }
        let expected = flight ? 9000.0 : 12000.0
        guard times.allSatisfy({ abs($0 - expected) < 500 }) else {
            throw Failure("Missing shot or incomplete recording. No CSV was written.")
        }
        return (lines.count - 1, times.reduce(0, +))
    }
}

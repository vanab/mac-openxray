import Foundation

/// Explicit playback only. No player, save, persistent settings or audio.
struct WindowFlight {
    let game: Game

    var level: String {
        switch game {
        case .soc: "l01_escape"
        case .cs: "marsh"
        case .cop: "zaton"
        }
    }

    func title(_ strings: LauncherStrings) -> String { strings("map.\(game.rawValue)") }

    var arguments: [String] {
        ["-\(game.rawValue)", "-nosplash", "-nointro", "-no_gamepad", "-i", "-silent_error_mode",
         "-force_flushlog", "-mac_showflight", "-mac_window", "-fsltx", "fsgame.ltx", "-mac_extreme",
         "-mac_uncapped", "-mac_far", "-mac_grass", "-mac_shafts", "-mac_counter", "-mac_flight",
         "-start", "server(\(level)/single) client(localhost)"]
    }

    func prepare(in directory: URL, resources: URL) throws {
        let plan = try Data(contentsOf: resources.appending(path: "\(game.rawValue)/flight.txt"))
        guard plan.starts(with: "XRFLIGHT1 \(level) 4\n".utf8) else {
            throw LaunchError("error.route")
        }
        try plan.write(to: directory.appending(path: "flight.txt"), options: .withoutOverwriting)
        let data = directory.appending(path: "_appdata_")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: false)
        let settings = """
        rs_always_active on
        rs_v_sync off
        snd_volume_eff 0
        snd_volume_music 0
        keypress_on_start 0
        vid_mode 1280x720
        vid_window_mode st_opt_windowed

        """
        try Data(settings.utf8).write(to: data.appending(path: "user.ltx"), options: .withoutOverwriting)
    }

    static func summary(in directory: URL, log: URL) throws -> LauncherMessage {
        let text = String(decoding: try Data(contentsOf: log), as: UTF8.self)
        guard text.contains("* Mac show finished.") else { return "flight.stopped" }
        guard text.contains("fullscreen 0, focus 1"), text.contains("hidden 0, focus 1, grabbed 0") else {
            throw LaunchError("error.window")
        }
        let file = directory.appending(path: "flight.csv")
        let rows = try String(contentsOf: file, encoding: .utf8).split(whereSeparator: \.isNewline)
        var elapsed = [Double](repeating: 0, count: 4)
        for line in rows.dropFirst() {
            let fields = line.split(separator: ",", maxSplits: 3, omittingEmptySubsequences: false)
            guard fields.count == 4, let index = Int(fields[0]), elapsed.indices.contains(index),
                  let ms = Double(fields[2]), ms.isFinite, ms > 0 else {
                throw LaunchError("error.frames")
            }
            elapsed[index] += ms
        }
        guard rows.first?.hasPrefix("shot,clock_ms,frame,") == true, elapsed.allSatisfy({ $0 >= 8900 }) else {
            throw LaunchError("error.flightReport")
        }
        let fps = Double(rows.count - 1) * 1000 / elapsed.reduce(0, +)
        return .flight(fps)
    }
}

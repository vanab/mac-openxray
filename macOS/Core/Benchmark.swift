import Foundation

/// Each run loads a private copy of the save with a fresh settings file.
/// The only output outside the session directory is a new CSV chosen by the caller.
struct Benchmark: Sendable {
    let save: URL
    let csv: URL
    let sun: Bool

    func prepare(in data: URL, game: Game) throws {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: csv.path),
              fm.isWritableFile(atPath: csv.deletingLastPathComponent().path) else {
            throw LaunchError("error.output")
        }
        let properties = try save.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard save.pathExtension.lowercased() == game.saveExtension, properties.isRegularFile == true,
              let length = properties.fileSize, (13...268_435_456).contains(length) else {
            throw LaunchError("error.saveType", game: game, game.saveExtension)
        }
        let input = try FileHandle(forReadingFrom: save)
        defer { try? input.close() }
        guard try input.read(upToCount: 4) == Data(repeating: 0xff, count: 4) else {
            throw LaunchError("error.saveHeader")
        }
        let saves = data.appending(path: "savedgames")
        try fm.createDirectory(at: saves, withIntermediateDirectories: true)
        try fm.copyItem(at: save, to: saves.appending(path: "benchmark.\(game.saveExtension)"))
        let settings = """
        rs_always_active on
        rs_v_sync off
        snd_volume_eff 0
        snd_volume_music 0
        keypress_on_start 0
        vid_window_mode st_opt_windowed

        """
        try Data(settings.utf8).write(to: data.appending(path: "user.ltx"), options: .withoutOverwriting)
    }

    var arguments: [String] {
        ["-mac_bench", "-silent_error_mode", "-no_gamepad", "-i"] +
            (sun ? ["-mac_bench_sun"] : []) +
            ["-start", "server(benchmark/single/alife/load) client(localhost)"]
    }

    func publish(from directory: URL) throws -> LauncherMessage {
        let file = directory.appending(path: "frames.csv")
        guard let raw = try? Data(contentsOf: file), let text = String(data: raw, encoding: .utf8) else {
            throw LaunchError("error.emptyReport")
        }
        let lines = text.split(whereSeparator: \.isNewline)
        let ms = lines.dropFirst().compactMap { line -> Double? in
            let cols = line.split(separator: ",", omittingEmptySubsequences: false)
            guard cols.count == 3,
                  let frame = Double(cols[0]), frame.isFinite && frame > 0,
                  let update = Double(cols[1]), update.isFinite && update >= 0,
                  let render = Double(cols[2]), render.isFinite && render >= 0 else { return nil }
            return frame
        }.sorted()
        guard lines.first == "frame,update,render", !ms.isEmpty, ms.count + 1 == lines.count else {
            throw LaunchError("error.incompleteReport")
        }
        let fps = Double(ms.count) * 1_000 / ms.reduce(0, +)
        let p95 = ms[(95 * ms.count - 1) / 100]
        let p99 = ms[(99 * ms.count - 1) / 100]
        try raw.write(to: csv, options: .withoutOverwriting)
        return .benchmark(fps, p95, p99, ms.count)
    }
}

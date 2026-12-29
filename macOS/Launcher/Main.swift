import SwiftUI

@main
enum Main {
    @MainActor static func main() async {
        let strings = LauncherStrings()
        let options = Array(CommandLine.arguments.dropFirst())
        guard let first = options.first, first.hasPrefix("--") else {
            OpenXRayApp.main()
            return
        }
        let testing = first == "--benchmark" || first == "--benchmark-sun"
        let expected = testing ? 4 : 2
        guard let mode = testing ? .play : EngineSession.Mode(rawValue: first),
              (expected...expected + 1).contains(options.count),
              let game = Game(rawValue: options[1]), mode != .diagnose || options.count == 2 else {
            print(strings("cli.usage"))
            exit(first == "--help" ? 0 : 64)
        }
        do {
            let root = options.count > expected ? URL(filePath: options[expected]) : (mode == .diagnose ? nil : game.suggestedDirectory())
            let benchmark = testing ? Benchmark(save: URL(filePath: options[2]), csv: URL(filePath: options[3]),
                                                sun: first == "--benchmark-sun") : nil
            var graphics = Graphics()
            try graphics.applyOverrides(ProcessInfo.processInfo.environment)
            let session = try EngineSession(game: game, mode: mode, root: root, graphics: graphics, benchmark: benchmark)
            let result = try await session.run()
            if let summary = result.summary { print(summary.localized(strings)) }
            if result.status != 0, let log = session.log {
                print(strings("cli.exit", String(result.status), log.path))
            }
            exit(result.status)
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}

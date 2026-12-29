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
        guard let mode = EngineSession.Mode(rawValue: first),
              (2...3).contains(options.count),
              let game = Game(rawValue: options[1]), mode != .diagnose || options.count == 2 else {
            print(strings("cli.usage"))
            exit(first == "--help" ? 0 : 64)
        }
        do {
            let root = options.count == 3 ? URL(filePath: options[2]) : (mode == .diagnose ? nil : game.suggestedDirectory())
            var graphics = Graphics()
            try graphics.applyOverrides(ProcessInfo.processInfo.environment)
            let session = try EngineSession(game: game, mode: mode, root: root, graphics: graphics)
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

import Foundation

struct LaunchError: LocalizedError {
    let message: LauncherMessage
    var errorDescription: String? { message.localized(LauncherStrings()) }

    init(_ key: String, _ arguments: String...) {
        message = .text(key, arguments)
    }

    init(_ key: String, game: Game, _ arguments: String...) {
        message = .game(key, game, arguments)
    }
}

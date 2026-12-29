import Foundation

/// Launcher-only preference. Do not change AppleLanguages or the game's locale.
enum LauncherLanguage: String, CaseIterable, Identifiable, Sendable {
    case system, en, ru, uk, de, pl
    static let key = "LauncherLanguage"

    var id: String { rawValue }
    var nativeName: String {
        switch self {
        case .system: current("language.system")
        case .en: "English"
        case .ru: "Русский"
        case .uk: "Українська"
        case .de: "Deutsch"
        case .pl: "Polski"
        }
    }

    static func stored(in defaults: UserDefaults = .standard) -> Self {
        Self(rawValue: defaults.string(forKey: key) ?? "") ?? .system
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.key)
    }

    func resolved(preferences: [String] = Locale.preferredLanguages) -> Self {
        guard self == .system else { return self }
        for preference in preferences {
            let code = Locale(identifier: preference).language.languageCode?.identifier ?? ""
            if let match = Self(rawValue: code), match != .system { return match }
        }
        return .en
    }

    var current: LauncherStrings { LauncherStrings(language: self) }
}

/// Use the selected lproj even when it differs from the application language.
/// The launcher can switch immediately, including messages created before the switch.
struct LauncherStrings: Sendable {
    let language: LauncherLanguage
    let locale: Locale
    private let bundle: Bundle

    init(language selection: LauncherLanguage = .stored(), resources: Bundle = .main) {
        let code = selection.resolved()
        language = code
        locale = Locale(identifier: code.rawValue)
        bundle = resources.url(forResource: code.rawValue, withExtension: "lproj")
            .flatMap(Bundle.init(url:)) ?? resources
    }

    func callAsFunction(_ key: String, _ arguments: String...) -> String {
        formatted(key, arguments)
    }

    func formatted(_ key: String, _ arguments: [String]) -> String {
        let pattern = bundle.localizedString(forKey: key, value: nil, table: nil)
        if arguments.isEmpty { return pattern }
        return String(format: pattern, locale: locale, arguments: arguments)
    }

    func number(_ value: Double, digits: Int) -> String {
        value.formatted(.number.locale(locale).precision(.fractionLength(digits)).grouping(.never))
    }
}

enum LauncherMessage: Equatable, Sendable, ExpressibleByStringLiteral {
    case text(String, [String])
    case game(String, Game, [String])
    case flight(Double)
    case benchmark(Double, Double, Double, Int)
    case verbatim(String)

    init(stringLiteral key: String) { self = .text(key, []) }

    init(error: Error) {
        self = (error as? LaunchError)?.message ?? .verbatim(error.localizedDescription)
    }

    func localized(_ strings: LauncherStrings) -> String {
        switch self {
        case .verbatim(let text): text
        case let .text(key, values): strings.formatted(key, values)
        case let .game(key, game, values): strings.formatted(key, [game.title(strings)] + values)
        case let .flight(fps): strings("flight.summary", strings.number(fps, digits: 1))
        case let .benchmark(fps, p95, p99, count):
            strings("test.summary", strings.number(fps, digits: 2), strings.number(p95, digits: 2),
                    strings.number(p99, digits: 2), count.formatted(.number.locale(strings.locale)))
        }
    }
}

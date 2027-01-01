import CoreGraphics
import Foundation

struct Graphics: Equatable, Sendable {
    enum Resolution: Hashable, Sendable {
        case scaled(Int)
        case fixed4K
    }

    enum Screen: String, CaseIterable, Identifiable, Sendable {
        case internalDisplay, primary, window, game

        var id: String { rawValue }
        func title(_ strings: LauncherStrings) -> String {
            self == .game ? strings("preset.custom") : strings("screen.\(rawValue)")
        }
    }

    enum Preset: String, CaseIterable, Identifiable, Sendable {
        case maximum, uncapped, custom

        var id: String { rawValue }
        func title(_ strings: LauncherStrings) -> String { strings("preset.\(rawValue)") }

        var arguments: [String] {
            switch self {
            case .maximum: ["-mac_extreme"]
            case .uncapped: ["-mac_extreme", "-mac_uncapped"]
            case .custom: []
            }
        }
    }

    enum Distance: String, CaseIterable, Identifiable, Sendable {
        case original, extended, far

        var id: String { rawValue }
        func title(_ strings: LauncherStrings) -> String { strings("distance.\(rawValue)") }

        var argument: String {
            switch self {
            case .original: "-mac_standard"
            case .extended: "-mac_extended"
            case .far: "-mac_far"
            }
        }
    }

    struct Display: Equatable, Sendable {
        let origin: CGPoint
        let size: CGSize
        let isRetina: Bool

        init(origin: CGPoint, size: CGSize, isRetina: Bool) {
            self.origin = origin
            self.size = size
            self.isRetina = isRetina
        }

        init(id: CGDirectDisplayID) {
            let bounds = CGDisplayBounds(id)
            origin = bounds.origin
            size = bounds.size
            isRetina = (CGDisplayCopyDisplayMode(id)?.pixelWidth ?? 0) >= Int(bounds.width * 1.5)
        }

        static var builtIn: CGDirectDisplayID? {
            var displays = [CGDirectDisplayID](repeating: 0, count: 32)
            var count: UInt32 = 0
            guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &count) == .success else { return nil }
            return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
        }
    }

    var screen: Screen
    var renderer: GameRenderer
    var tessellation: Bool
    var preset: Preset
    var distance: Distance
    var grassShadows: Bool
    var sunShafts: Bool
    var scale: Int
    var fixed4K: Bool
    var showFPS: Bool

    init(defaults: UserDefaults = .standard) {
        screen = Screen(rawValue: defaults.string(forKey: "Screen") ?? "") ?? .internalDisplay
        renderer = GameRenderer.preferred(defaults.string(forKey: "GameRenderer"))
        tessellation = defaults.object(forKey: "Tessellation") as? Bool ?? true
        preset = Preset(rawValue: defaults.string(forKey: "Preset") ?? "") ?? .maximum
        distance = Distance(rawValue: defaults.string(forKey: "Distance") ?? "") ?? .far
        grassShadows = defaults.object(forKey: "GrassShadows") as? Bool ?? true
        sunShafts = defaults.object(forKey: "SunShafts") as? Bool ?? true
        let saved = defaults.integer(forKey: "Scale")
        scale = Self.scales.contains(saved) ? saved : Self.defaultScale
        fixed4K = defaults.bool(forKey: "Fixed4K")
        showFPS = defaults.bool(forKey: "ShowFPS")
    }


    func save(to defaults: UserDefaults = .standard) {
        defaults.set(screen.rawValue, forKey: "Screen")
        defaults.set(renderer.rawValue, forKey: "GameRenderer")
        defaults.set(tessellation, forKey: "Tessellation")
        defaults.set(preset.rawValue, forKey: "Preset")
        defaults.set(distance.rawValue, forKey: "Distance")
        defaults.set(grassShadows, forKey: "GrassShadows")
        defaults.set(sunShafts, forKey: "SunShafts")
        defaults.set(scale, forKey: "Scale")
        defaults.set(fixed4K, forKey: "Fixed4K")
        defaults.set(showFPS, forKey: "ShowFPS")
    }


    static let defaultScale = 75
    static let scales = [100, 85, 75, 70, 65, 60, 50]

    var selectedResolution: Resolution {
        get { fixed4K ? .fixed4K : .scaled(scale) }
        set {
            fixed4K = newValue == .fixed4K
            if case .scaled(let percent) = newValue { scale = percent }
        }
    }

    var display: Display {
        if screen != .primary, let builtIn = Display.builtIn {
            return Display(id: builtIn)
        }
        return Display(id: CGMainDisplayID())
    }

    var arguments: [String] {
        let quality = preset == .custom ? [] : [
            distance.argument,
            grassShadows ? "-mac_grass" : "-mac_nograss",
            sunShafts ? "-mac_shafts" : "-mac_noshafts"
        ]
        return preset.arguments + quality + (screen == .window ? ["-mac_window"] : []) +
            [showFPS ? "-mac_counter" : "-mac_nocounter"]
    }

    // Only gameplay can use the monitor, window mode and pixel size saved in user.ltx.
    // The flythrough has its own window and still needs the launcher display settings.
    var playEnvironment: [String: String] {
        screen == .game ? rendererEnvironment : environment(for: display)
    }

    func renderPercent(_ percent: Int, display: Display) -> Int {
        percent * (display.isRetina ? 2 : 1)
    }

    func pixelSize(_ percent: Int, display: Display) -> (width: Int, height: Int) {
        let points = screen == .window
            ? CGSize(width: min(1280, display.size.width), height: min(720, display.size.height)) : display.size
        let factor = renderPercent(percent, display: display)
        func scaled(_ value: CGFloat) -> Int { ((Int(value) * factor / 100) + 1) & ~1 }
        return (scaled(points.width), scaled(points.height))
    }

    func resolution(_ percent: Int, display: Display) -> String {
        let size = pixelSize(percent, display: display)
        return "\(size.width) × \(size.height)"
    }

    var rendererEnvironment: [String: String] {
        [
            "OPENXRAY_METAL": renderer == .metal ? "1" : "0",
            "OPENXRAY_TESSELLATION": renderer == .metal && tessellation ? "1" : "0"
        ]
    }

    mutating func applyOverrides(_ environment: [String: String]) throws {
        func flag(_ key: String) throws -> Bool? {
            switch environment[key] {
            case nil: nil
            case "0": false
            case "1": true
            default: throw LaunchError("error.flag", key)
            }
        }
        if let metal = try flag("OPENXRAY_METAL") {
            guard !metal || GameRenderer.metalAvailable else {
                throw LaunchError("error.metalUnavailable")
            }
            renderer = metal ? .metal : .openGL
        }
        if let enabled = try flag("OPENXRAY_TESSELLATION") { tessellation = enabled }
    }

    func environment(for selected: Display) -> [String: String] {
        rendererEnvironment.merging([
            "OPENXRAY_DISPLAY_ORIGIN": "\(Int(selected.origin.x)),\(Int(selected.origin.y))",
            "OPENXRAY_RENDER_PERCENT": String(renderPercent(scale, display: selected)),
            "OPENXRAY_FIXED_4K": fixed4K ? "1" : "0"
        ]) { _, value in value }
    }
}

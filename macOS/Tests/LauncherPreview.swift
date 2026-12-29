import SwiftUI

/// Render the actual SwiftUI controls in an unordered window. No desktop capture,
/// real defaults, user paths or game data are involved.
@main @MainActor
enum LauncherPreview {
    static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let folder = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "local.openxray.preview.\(UUID())"
        guard let defaults = UserDefaults(suiteName: suite) else { throw CocoaError(.fileReadUnknown) }
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("soc", forKey: "SelectedGame")
        defaults.set("uncapped", forKey: "Preset")
        defaults.set(true, forKey: "Fixed4K")
        let model = LauncherModel(defaults: defaults) { _, _ in nil }
        let window = makeWindow(LauncherView(model: model))
        let fixture = folder.appending(path: "setup_stalker_cs_2.1.0.10-1.bin")
        try Data([0]).write(to: fixture, options: .withoutOverwriting)
        defer { try? files.removeItem(at: fixture) }
        let media = try GOGInstaller(game: .cs, file: fixture)
        for language in LauncherLanguage.allCases where language != .system {
            model.language = language
            let dark = language == .ru || language == .de
            try render(window, to: folder.appending(path: "\(language.rawValue).png"), dark: dark, width: 640)
            precondition(model.installation == nil && !model.busy && model.strings.language == language)
            let sheet = GOGImportSheet(installer: media, model: model, parent: URL(filePath: "/Volumes/Games"))
            let dialog = makeWindow(sheet.environment(\.locale, model.strings.locale))
            try render(dialog, to: folder.appending(path: "gog-\(language.rawValue).png"), dark: dark, width: 504)
        }
    }

    static func makeWindow<V: View>(_ view: V) -> NSWindow {
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 640, height: 620),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.contentView?.wantsLayer = true
        return window
    }

    static func render(_ window: NSWindow, to file: URL, dark: Bool, width: CGFloat) throws {
        guard let content = window.contentView else { throw CocoaError(.fileWriteUnknown) }
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.12))
        window.setContentSize(content.fittingSize)
        content.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06))
        let bounds = content.bounds
        precondition(!window.isVisible && bounds.width == width && bounds.height < 700)
        window.display()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        guard let rep = content.bitmapImageRepForCachingDisplay(in: bounds),
              let context = NSGraphicsContext(bitmapImageRep: rep),
              let layer = content.layer else { throw CocoaError(.fileWriteUnknown) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSColor.windowBackgroundColor.setFill()
            bounds.fill()
            CATransaction.flush()
            context.cgContext.translateBy(x: 0, y: bounds.height)
            context.cgContext.scaleBy(x: 1, y: -1)
            layer.render(in: context.cgContext)
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: file, options: .atomic)
        print(file.lastPathComponent, Int(bounds.width), Int(bounds.height))
    }
}

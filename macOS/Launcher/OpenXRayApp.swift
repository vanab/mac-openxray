import SwiftUI

struct OpenXRayApp: App {
    var body: some Scene {
        Window(Text(verbatim: Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "OpenXRay"), id: "launcher") {
            LauncherView()
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}

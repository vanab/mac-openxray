import SwiftUI

struct GraphicsSelection: View {
    @Binding var graphics: Graphics
    let strings: LauncherStrings
    @State private var display = Graphics.Display(id: CGMainDisplayID())
    @State private var hasInternalScreen = true

    private func refreshDisplay() {
        hasInternalScreen = Graphics.Display.builtIn != nil
        display = graphics.display
    }

    private var screenSelection: Binding<Graphics.Screen> {
        Binding(
            get: { graphics.screen == .internalDisplay && !hasInternalScreen ? .primary : graphics.screen },
            set: { graphics.screen = $0 }
        )
    }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 13) {
            GridRow {
                Text(strings("graphics.screen")).accessibilityHidden(true)
                Picker(strings("graphics.screen"), selection: screenSelection) {
                    ForEach(Graphics.Screen.allCases) { item in
                        if item != .internalDisplay || hasInternalScreen {
                            Text(item.title(strings)).tag(item)
                        }
                    }
                }
                .labelsHidden()
                .frame(minWidth: 204, maxWidth: .infinity, alignment: .leading)
                Text(strings("graphics.resolution")).padding(.leading, 10).accessibilityHidden(true)
                if graphics.screen == .game {
                    Text(strings("preset.custom")).foregroundStyle(.secondary)
                } else {
                    Picker(strings("graphics.resolution"), selection: $graphics.selectedResolution) {
                        Text(verbatim: "3840 × 2160 · 4K").tag(Graphics.Resolution.fixed4K)
                        ForEach(Graphics.scales, id: \.self) { percent in
                            Text(verbatim: "\(graphics.resolution(percent, display: display)) · \(percent)%")
                                .tag(Graphics.Resolution.scaled(percent))
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(strings("help.resolution"))
                }
            }
            GridRow {
                Text(strings("graphics.preset")).accessibilityHidden(true)
                Picker(strings("graphics.preset"), selection: $graphics.preset) {
                    ForEach(Graphics.Preset.allCases) { preset in
                        Text(preset.title(strings)).tag(preset)
                    }
                }
                .labelsHidden()
                .frame(minWidth: 204, maxWidth: .infinity, alignment: .leading)
                .help(strings("help.preset"))
                Text(strings("graphics.distance")).padding(.leading, 10).accessibilityHidden(true)
                Picker(strings("graphics.distance"), selection: $graphics.distance) {
                    ForEach(Graphics.Distance.allCases) { distance in
                        Text(distance.title(strings)).tag(distance)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(strings("help.distance"))
                .disabled(graphics.preset == .custom)
            }
            GridRow {
                Text(strings("graphics.renderer")).accessibilityHidden(true)
                Picker(strings("graphics.renderer"), selection: $graphics.renderer) {
                    ForEach(GameRenderer.available) { renderer in
                        Text(renderer.title).tag(renderer)
                    }
                }
                .labelsHidden()
                .frame(minWidth: 204, maxWidth: .infinity, alignment: .leading)
                .help(strings("help.renderer"))
                Toggle(strings("graphics.tessellation"), isOn: $graphics.tessellation)
                    .toggleStyle(.checkbox)
                    .padding(.leading, 10)
                    .gridCellColumns(2)
                    .disabled(graphics.renderer != .metal)
                    .help(strings("help.tessellation"))
            }
            GridRow {
                HStack {
                    if graphics.preset == .custom {
                        Text(strings("graphics.custom"))
                            .foregroundStyle(.secondary)
                    } else {
                        Toggle(strings("graphics.sun"), isOn: $graphics.sunShafts)
                            .help(strings("help.sun"))
                        Spacer()
                        Toggle(strings("graphics.grass"), isOn: $graphics.grassShadows)
                    }
                    Spacer()
                    Toggle(strings("graphics.counter"), isOn: $graphics.showFPS)
                }
                .toggleStyle(.checkbox)
                .gridCellColumns(4)
            }
        }
        .onChange(of: graphics.screen, initial: true) { refreshDisplay() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            refreshDisplay()
        }
    }
}

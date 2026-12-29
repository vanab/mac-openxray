import SwiftUI

struct LauncherActions: View {
    let model: LauncherModel

    var body: some View {
        let strings = model.strings
        HStack {
            Button(strings("actions.profile"), systemImage: "folder", action: model.showProfile)
                .help(strings("help.profile"))
            if model.report != nil {
                Button(strings("actions.report"), systemImage: "chart.line.uptrend.xyaxis", action: model.showLog)
            } else if model.log != nil {
                Button(strings("actions.log"), systemImage: "doc.text", action: model.showLog)
            }
            Spacer()
            if model.importing {
                Button(strings("gog.stop"), action: model.stopImport)
            } else if model.testing {
                Button(strings("test.stop"), action: model.stopBenchmark)
            } else if model.installation == nil {
                Button(strings("actions.diagnose"), action: model.check)
                    .disabled(model.busy)
            } else {
                Menu {
                    Button(strings("actions.checkFiles"), action: model.check)
                    Section(strings("flight.window")) {
                        Button(strings("flight.show", WindowFlight(game: model.game).title(strings)), action: model.showFlight)
                    }
                    Section(strings("test.menu")) {
                        Button(strings("test.panorama")) { model.runBenchmark(sun: false) }
                        Button(strings("test.sun")) { model.runBenchmark(sun: true) }
                    }
                    .disabled(model.graphics.preset == .custom)
                } label: {
                    Text(strings("actions.check"))
                } primaryAction: {
                    model.check()
                }
                .fixedSize()
                .disabled(model.busy)
                .help(strings("help.check"))
            }
            Button(strings("actions.play"), systemImage: "play.fill", action: model.play)
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canPlay)
        }
        .controlSize(.large)
    }
}

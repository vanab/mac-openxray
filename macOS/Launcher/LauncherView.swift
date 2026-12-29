import SwiftUI

struct LauncherView: View {
    @State var model = LauncherModel()
    @State private var targeted = false
    private static let cover = Bundle.main.url(forResource: "OpenXRayCover", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        let strings = model.strings
        VStack(spacing: 0) {
            ZStack(alignment: .topTrailing) {
                if let cover = Self.cover {
                    Image(nsImage: cover)
                        .resizable()
                        .scaledToFit()
                        .accessibilityHidden(true)
                }
                LanguageMenu(model: model)
                    .padding(14)
            }
            VStack(alignment: .leading, spacing: 18) {
                Picker(strings("game.select"), selection: $model.game) {
                    ForEach(Game.allCases) { game in
                        Text(game.title(strings)).tag(game)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.large)
                .frame(maxWidth: .infinity, alignment: .center)
                .disabled(model.busy)
                FolderSelection(model: model, targeted: targeted)
                GraphicsSelection(graphics: $model.graphics, strings: strings)
                    .disabled(model.busy)
                StatusLine(model: model)
                Divider()
                LauncherActions(model: model)
            }
            .padding(22)
        }
        .frame(width: 640)
        .fixedSize(horizontal: false, vertical: true)
        .environment(\.locale, strings.locale)
        .onChange(of: model.game) { model.loadGame() }
        .onDisappear { model.stopImport() }
        .sheet(item: $model.pendingInstaller) { source in
            GOGImportSheet(installer: source, model: model)
                .environment(\.locale, strings.locale)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !model.busy, let first = urls.first, urls.count == 1 else { return false }
            if ["exe", "bin"].contains(first.pathExtension.lowercased()) {
                model.prepareImport(first)
                return model.pendingInstaller != nil
            }
            model.select(first)
            return model.installation != nil
        } isTargeted: { active in
            targeted = active
        }
    }
}

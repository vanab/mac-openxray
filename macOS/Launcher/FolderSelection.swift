import SwiftUI

struct FolderSelection: View {
    let model: LauncherModel
    let targeted: Bool

    var body: some View {
        let strings = model.strings
        HStack(spacing: 14) {
            Image(systemName: model.installation == nil ? "folder.badge.plus" : "folder.fill")
                .font(.largeTitle)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: "S.T.A.L.K.E.R. · \(model.game.englishTitle) \(model.game.version)")
                    .font(.headline)
                if let folder = model.installation?.root {
                    Text(folder.path(percentEncoded: false))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .help(folder.path)
                } else {
                    Text(strings("folder.drop"))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                Button("GOG…", systemImage: "shippingbox", action: model.chooseInstaller)
                    .help(strings("gog.title"))
                    .accessibilityLabel(strings("gog.title"))
                Button(strings(model.installation == nil ? "folder.choose" : "folder.change"), action: model.chooseDirectory)
                    .keyboardShortcut("o")
            }
            .fixedSize()
            .disabled(model.busy)
        }
        .padding(16)
        .background(.background.secondary, in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(targeted ? Color.accentColor : .secondary.opacity(0.18), lineWidth: targeted ? 2 : 1)
        }
    }
}

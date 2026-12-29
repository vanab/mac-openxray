import SwiftUI

struct GOGImportSheet: View {
    let installer: GOGInstaller
    let model: LauncherModel
    @Environment(\.dismiss) private var dismiss
    @State private var parent: URL
    @State private var language: GOGContentLanguage

    init(installer: GOGInstaller, model: LauncherModel,
         parent: URL = URL.homeDirectory.appending(path: "Games", directoryHint: .isDirectory)) {
        self.installer = installer
        self.model = model
        _parent = State(initialValue: parent)
        let available = installer.contentLanguages
        let suggested = available.first { $0.language == model.strings.language } ?? .en
        _language = State(initialValue: suggested)
    }

    private var destination: URL {
        parent.appending(path: installer.folderName, directoryHint: .isDirectory)
    }

    var body: some View {
        let strings = model.strings
        let exists = GOGImport.exists(destination)
        VStack(alignment: .leading, spacing: 16) {
            Label(strings("gog.title"), systemImage: "shippingbox")
                .font(.title2.bold())
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: "\(installer.game.title(strings)) · \(installer.game.version)").font(.headline)
                Text(installer.source.lastPathComponent)
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(.secondary)
                    .help(installer.source.path)
            }
            if installer.contentLanguages.isEmpty {
                Text(strings("gog.fixedLanguage")).foregroundStyle(.secondary)
            } else {
                Picker(strings("gog.language"), selection: $language) {
                    ForEach(installer.contentLanguages) { item in
                        Text(verbatim: item.language.nativeName).tag(item)
                    }
                }
            }
            Divider()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(strings("gog.destination")).font(.headline)
                    Text(destination.path(percentEncoded: false))
                        .lineLimit(2).truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(destination.path)
                }
                Spacer()
                Button(strings("folder.change"), action: chooseParent)
                    .fixedSize()
            }
            if exists {
                Label(strings("gog.exists"), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            } else {
                Text(strings("gog.notice")).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button(strings("gog.cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(strings("gog.install")) {
                    model.startImport(installer, language: language, destination: destination)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(exists)
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 504)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func chooseParent() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = parent
        panel.message = model.strings("gog.chooseParent", installer.folderName)
        panel.prompt = model.strings("folder.select")
        if panel.runModal() == .OK, let folder = panel.url { parent = folder }
    }
}

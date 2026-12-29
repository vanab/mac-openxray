import SwiftUI

struct LanguageMenu: View {
    @Bindable var model: LauncherModel

    var body: some View {
        let strings = model.strings
        Menu {
            Picker(strings("language.label"), selection: $model.language) {
                Text(strings("language.system")).tag(LauncherLanguage.system)
                Divider()
                ForEach(LauncherLanguage.allCases.filter { $0 != .system }) { language in
                    Text(verbatim: language.nativeName).tag(language)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label(strings.language.nativeName, systemImage: "globe")
                .font(.callout)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.black.opacity(0.56), in: Capsule())
        .accessibilityLabel(strings("language.label"))
        .accessibilityValue(strings.language.nativeName)
        .help(strings("language.help"))
    }
}

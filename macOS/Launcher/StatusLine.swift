import SwiftUI

struct StatusLine: View {
    let model: LauncherModel

    var body: some View {
        let strings = model.strings
        Group {
            if let operation = model.operation {
                HStack {
                    if let fraction = model.importProgress {
                        ProgressView(value: fraction)
                            .progressViewStyle(.linear)
                            .frame(width: 125)
                            .accessibilityLabel(operation.localized(strings))
                        Text(fraction.formatted(.percent.locale(strings.locale).precision(.fractionLength(0))))
                            .monospacedDigit()
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Text(operation.localized(strings))
                }
            } else if let issue = model.issue {
                Label(issue.localized(strings), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else if let status = model.status {
                Label(status.localized(strings), systemImage: "checkmark.circle.fill")
            } else if model.installation != nil {
                Label {
                    Text(strings(model.game == .soc ? "status.experimental" : "status.ready"))
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            } else {
                Label(strings("status.missing", model.game.archiveHint(strings)), systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: 18, alignment: .leading)
    }
}

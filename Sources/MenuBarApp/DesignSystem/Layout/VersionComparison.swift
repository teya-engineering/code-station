import SwiftUI
import StationCore

// A release offered beside the version in use. The arrow carries direction without
// treating the installed version as broken merely because a newer one exists.
struct VersionComparison: View {
    let installed: String
    var available: String?

    var body: some View {
        HStack(spacing: Space.xl) {
            version(installed, label: "IN USE", tint: .primary)
            if let available {
                Image(systemName: "arrow.right")
                    .font(Typography.body)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                version(available, label: "AVAILABLE", tint: Theme.accent)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func version(_ value: String, label: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(label).capsText().foregroundStyle(.secondary)
            Text(value)
                .font(Typography.code.weight(.semibold))
                .foregroundStyle(tint)
                .contentTransition(.numericText())
                .textSelection(.enabled)
        }
    }
}

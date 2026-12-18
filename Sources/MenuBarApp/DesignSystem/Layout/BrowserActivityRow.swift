import SwiftUI
import StationCore

struct BrowserActivityRow: View {
    let title: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
            Label("Browser", systemImage: "globe")
                .scaledText(Typography.Size.caption, .semibold)
                .fixedSize()
            Text(verbatim: title)
                .scaledText(Typography.Size.detail)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .surface(Theme.sunken, cornerRadius: Radius.control)
        .hoverFill()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Browser activity ended: \(title)")
        .transition(.fadeIn)
    }
}

import SwiftUI

struct OverviewHeader<Identity: View, Tools: View>: View {
    let metrics: SessionOverviewMetrics
    let showSidebar: (() -> Void)?
    let start: (() -> Void)?
    let canStart: Bool
    let menuLabel: String
    let menu: () -> [MenuEntry]
    @ViewBuilder let identity: Identity
    @ViewBuilder let tools: Tools

    var body: some View {
        HStack(spacing: metrics.stacked ? Space.md : Space.lg) {
            if let showSidebar {
                GlyphButton(icon: "sidebar.left", action: showSidebar)
                    .accessibilityLabel("Show sidebar")
                    .appTooltip("Show sidebar")
                    .transition(.fadeIn)
            }
            identity
            HStack(spacing: Space.md) {
                tools
                if let start {
                    Group {
                        if metrics.narrow {
                            GlyphButton(icon: "plus", side: ControlHeight.lg, raised: true, action: start)
                        } else {
                            ActionButton(title: "New session", tone: .green, icon: "plus", action: start)
                        }
                    }
                    .disabled(!canStart)
                    .accessibilityLabel("New session")
                    .controlFocusRing()
                    .transition(.fadeIn)
                }
                GlyphButton(icon: "ellipsis")
                    .appMenu(showsFocusRing: true, menu)
                    .accessibilityLabel(menuLabel)
                    .appTooltip(menuLabel)
            }
            .fixedSize()
        }
        .padding(.horizontal, metrics.inset)
        .headerBand(height: metrics.header)
    }
}

struct OverviewPolicyLabel: View {
    let icon: String
    let text: String
    let iconOnly: Bool
    let ink: Color
    let fill: Color

    var body: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: icon)
                .font(Typography.caption.weight(.semibold))
                .contentTransition(.symbolEffect(.replace))
            if !iconOnly {
                Text(text)
                    .font(Typography.caption.weight(.semibold))
                    .lineLimit(1)
                    .contentTransition(.numericText())
                MenuChevron(size: Typography.Size.micro, tint: ink)
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, Space.md)
        .frame(height: ControlHeight.sm)
        .background(Capsule().fill(fill))
        .contentShape(Capsule())
        .fixedSize()
        .motion(Motion.control, value: text)
        .motion(Motion.control, value: fill)
    }
}

struct OverviewLayout<Sessions: View, Related: View, Shortcuts: View, Summary: View>: View {
    let metrics: SessionOverviewMetrics
    @ViewBuilder let sessions: Sessions
    @ViewBuilder let related: Related
    @ViewBuilder let shortcuts: Shortcuts
    @ViewBuilder let summary: Summary

    var body: some View {
        let columns = metrics.stacked
            ? AnyLayout(VStackLayout(spacing: metrics.group))
            : AnyLayout(HStackLayout(alignment: .top, spacing: metrics.columnGap))
        ScrollView {
            VStack(alignment: .leading, spacing: metrics.group) {
                sessions
                columns {
                    related
                        .frame(width: metrics.stacked ? nil : metrics.projectsWidth)
                        .arrivesInTurn(1)
                    shortcuts.arrivesInTurn(2)
                }
                summary.arrivesInTurn(3)
            }
            .padding(.horizontal, metrics.inset)
            .padding(.vertical, metrics.group)
            .frame(maxWidth: SessionOverviewMetrics.maximumWidth)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
        }
    }
}

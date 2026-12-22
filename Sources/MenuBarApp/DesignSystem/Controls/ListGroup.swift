import SwiftUI
import StationCore

// A group of rows in a list pane, such as the Grafana servers on the MCP page. The header
// is a full-width row a control tall, with its chevron in a small tile of its own that
// lights up under the pointer. The rows sit indented under it and hang from a thin guide
// line that starts under the chevron, the same way a project's sessions hang in the
// sidebar. The line draws down as the group opens and darkens while the header is under
// the pointer. A row marked with `.listGroupSelection` lights up its own stretch of the
// line in the accent.
struct ListGroup<Marker: View, Trailing: View, Content: View>: View {
    let title: String
    let count: Int
    @Binding var expanded: Bool
    @ViewBuilder var marker: Marker
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            header
            if expanded {
                VStack(spacing: Space.xxs) { content }
                    .padding(.leading, ListGroupMetrics.indent)
                    .overlayPreferenceValue(ListGroupSelectionKey.self) { selected in
                        GeometryReader { proxy in
                            ListGroupGuide(hovering: hovering,
                                           selected: selected.map { proxy[$0] })
                        }
                        .allowsHitTesting(false)
                    }
                    .transition(.fold)
            }
        }
        // Opening reveals and closing leaves, which is the quicker of the two.
        .motion(expanded ? Motion.reveal : Motion.leave, value: expanded)
    }

    private var header: some View {
        HStack(spacing: Space.md) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: Space.md) {
                    DisclosureChevron(expanded: expanded, leaning: hovering)
                        .foregroundStyle(hovering ? Color.primary : Color.secondary)
                        .frame(width: ControlHeight.sm, height: ControlHeight.sm)
                        .background(RoundedRectangle(cornerRadius: Radius.inset)
                            .fill(hovering ? Theme.field : .clear))
                        .overlay(RoundedRectangle(cornerRadius: Radius.inset)
                            .strokeBorder(hovering ? Theme.border : .clear))
                    marker
                    Text(title)
                        .font(Typography.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    CountBadge(count: count)
                    Spacer(minLength: 0)
                }
                .frame(height: ControlHeight.xl)
                .contentShape(Rectangle())
                .motion(Motion.hover, value: hovering)
            }
            .buttonStyle(.plain)
            .onPointerHover { hovering = $0 }
            .accessibilityLabel("\(title), \(counted(count, "server"))")
            .accessibilityValue(expanded ? "expanded" : "collapsed")
            trailing
        }
        .padding(.horizontal, Space.sm)
    }
}

extension ListGroup where Marker == EmptyView {
    init(title: String, count: Int, expanded: Binding<Bool>,
         @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.init(title: title, count: count, expanded: expanded,
                  marker: { EmptyView() }, trailing: trailing, content: content)
    }
}

extension ListGroup where Marker == EmptyView, Trailing == EmptyView {
    init(title: String, count: Int, expanded: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self.init(title: title, count: count, expanded: expanded,
                  marker: { EmptyView() }, trailing: { EmptyView() }, content: content)
    }
}

enum ListGroupMetrics {
    // The line runs under the middle of the chevron's tile.
    static let guideX = Space.sm + ControlHeight.sm / 2
    static let indent = Space.sm + ControlHeight.sm + Space.xs
    static let guideWidth: CGFloat = 1
    static let selectedWidth: CGFloat = 2
}

private struct ListGroupGuide: View {
    let hovering: Bool
    let selected: CGRect?

    @State private var drawn = false

    var body: some View {
        GeometryReader { proxy in
            let x = ListGroupMetrics.guideX
            ZStack(alignment: .topLeading) {
                Path { path in
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: proxy.size.height))
                }
                .trim(from: 0, to: drawn ? 1 : 0)
                .stroke(hovering ? Theme.secondaryText.opacity(0.6) : Theme.border,
                        lineWidth: ListGroupMetrics.guideWidth)
                .motion(Motion.hover, value: hovering)
                if let selected {
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: ListGroupMetrics.selectedWidth,
                               height: max(0, selected.height - Space.md))
                        .offset(x: x - ListGroupMetrics.selectedWidth / 2,
                                y: selected.minY + Space.md / 2)
                        .transition(.opacity)
                }
            }
            .motion(Motion.control, value: selected)
        }
        .accessibilityHidden(true)
        .onAppear { drawn = true }
        .motion(Motion.draw, value: drawn)
    }
}

private struct ListGroupSelectionKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

extension View {
    // Marks the row inside a `ListGroup` that is picked, so its stretch of the guide line
    // takes the accent.
    func listGroupSelection(_ selected: Bool) -> some View {
        anchorPreference(key: ListGroupSelectionKey.self, value: .bounds) { selected ? $0 : nil }
    }

    // Fades the bottom edge of a scrolling list while there is more below, so a cut-off
    // row reads as the list going on rather than as the end.
    func fadesWhenMoreBelow(_ colour: Color) -> some View {
        modifier(MoreBelowFade(colour: colour))
    }
}

private struct MoreBelowFade: ViewModifier {
    let colour: Color

    @State private var moreBelow = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height - geometry.contentOffset.y - geometry.containerSize.height > Space.xs
            } action: { _, more in
                moreBelow = more
            }
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [colour.opacity(0), colour], startPoint: .top, endPoint: .bottom)
                    .frame(height: ControlHeight.xl)
                    .opacity(moreBelow ? 1 : 0)
                    .motion(Motion.reveal, value: moreBelow)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

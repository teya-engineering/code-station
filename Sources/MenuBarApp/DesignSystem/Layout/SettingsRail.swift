import SwiftUI
import StationCore

enum SettingsRailMetrics {
    // Wide enough for the lifetime card's picks and a project row with its checkout
    // choice on one line.
    static let width: CGFloat = 348
    // The least the main column needs before the rail gives up its side and folds under
    // it: a session row at its narrowest, with the page's padding.
    static let minimumMainWidth: CGFloat = 540
}

// A page that keeps the things you change about it beside the work rather than under
// it: the main column on the left, and a rail of cards on the right. Each scrolls on its
// own, so the rail's cards stay on screen however long the main column grows. In a pane
// too narrow for both, the rail folds under the main column and the two scroll as one.
//
// The rail owns the scrolling and the page's padding, so the main column is passed as
// plain content. A card can be brought into view from elsewhere on the page, such as a
// header pill that leads to it: give the card an `.id`, pass it as `revealID`, and move
// `revealTrigger` on.
struct SettingsRail<Main: View, Rail: View>: View {
    var revealID: String? = nil
    var revealTrigger = 0
    @ViewBuilder let main: Main
    @ViewBuilder let rail: Rail

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat?

    private var folds: Bool {
        guard let width else { return false }
        return width < SettingsRailMetrics.minimumMainWidth + SettingsRailMetrics.width + Space.xxxl
    }

    var body: some View {
        ScrollViewReader { reader in
            Group {
                if folds {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.xxl) {
                            main
                            cards
                        }
                        .padding(Space.xxxl)
                    }
                } else {
                    HStack(alignment: .top, spacing: 0) {
                        ScrollView {
                            main
                                .padding(Space.xxxl)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        ScrollView {
                            cards
                                .padding(.vertical, Space.xxxl)
                                .padding(.trailing, Space.xxxl)
                        }
                        .frame(width: SettingsRailMetrics.width + Space.xxxl)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onChange(of: revealTrigger) {
                guard let revealID else { return }
                if reduceMotion {
                    reader.scrollTo(revealID, anchor: .top)
                } else {
                    withAnimation(Motion.reveal) { reader.scrollTo(revealID, anchor: .top) }
                }
            }
        }
    }

    private var cards: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            rail
        }
        .frame(maxWidth: folds ? .infinity : SettingsRailMetrics.width, alignment: .leading)
    }
}

// One card on the rail: a name, an optional reading at its end, and what it holds. A card
// for an action that cannot be undone wears a dashed edge in the deletion colour instead
// of the card's own.
struct RailCard<Accessory: View, Content: View>: View {
    enum Tone { case plain, danger }

    let title: String
    var tone: Tone = .plain
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(spacing: Space.md) {
                Text(title)
                    .font(Typography.body.weight(.semibold))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Space.md)
                accessory
            }
            content
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.floating)
            .fill(tone == .danger ? Theme.deletion.opacity(0.04) : Theme.card))
        .overlay {
            switch tone {
            case .plain:
                RoundedRectangle(cornerRadius: Radius.floating).stroke(Theme.border)
            case .danger:
                RoundedRectangle(cornerRadius: Radius.floating)
                    .stroke(Theme.deletion.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
    }
}

extension RailCard where Accessory == EmptyView {
    init(title: String, tone: Tone = .plain, @ViewBuilder content: () -> Content) {
        self.init(title: title, tone: tone, accessory: { EmptyView() }, content: content)
    }
}

// The small capitals at the end of a rail card's name: a count, or the rule in force.
struct RailReading: View {
    let text: String
    var tint: Color = .secondary

    var body: some View {
        Text(text.uppercased())
            .capsText()
            .foregroundStyle(tint)
            .lineLimit(1)
            .contentTransition(.numericText())
    }
}

// One fact on a rail card with the action that changes it: a caps label, the value, and
// a control at the end.
struct RailFact<Action: View>: View {
    let label: String
    let value: String
    var monospaced = false
    var valueTint: Color = .primary
    @ViewBuilder let action: Action

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(label.uppercased())
                    .capsText()
                    .foregroundStyle(.tertiary)
                Text(value)
                    .font(monospaced ? Typography.data : Typography.body)
                    .foregroundStyle(valueTint)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .contentTransition(.opacity)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Space.md)
            action
        }
        .padding(.vertical, Space.sm)
    }
}

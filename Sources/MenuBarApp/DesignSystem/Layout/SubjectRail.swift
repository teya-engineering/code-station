import SwiftUI
import StationCore

// A line drawn down the leading edge of whatever a floating card is about, such as the
// answer a second opinion will read, so the subject is marked in the window and not only
// named in the card. It draws from the top while shown and fades when put away.
struct SubjectRail: ViewModifier {
    // What the line says about the text it stands beside.
    enum Tone: Equatable {
        // Under the pointer, with nothing chosen yet.
        case quiet
        // An action is about to take it, or a card is open on it.
        case accent
        // An action has just taken it.
        case done

        var colour: Color {
            switch self {
            case .quiet: Theme.dotOff
            case .accent: Theme.accent
            case .done: Theme.addition
            }
        }
    }

    let shown: Bool
    var tone = Tone.accent

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated static let width: CGFloat = 3
    // How far out from the leading edge of its subject the line stands.
    nonisolated static let gutter = Space.lg
    nonisolated static let stroke = StrokeStyle(lineWidth: width, lineCap: .round)

    func body(content: Content) -> some View {
        content.overlay(alignment: .leading) {
            Line()
                .trim(from: 0, to: shown || reduceMotion ? 1 : 0)
                .stroke(tone.colour, style: Self.stroke)
                .frame(width: Self.width)
                .opacity(shown ? 1 : 0)
                .offset(x: -Self.gutter)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .motion(shown ? Motion.draw : Motion.leave, value: shown)
        }
    }

    struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.midX, y: rect.minY + Self.cap))
                path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - Self.cap))
            }
        }

        private static let cap = SubjectRail.width / 2
    }
}

extension View {
    func subjectRail(_ shown: Bool, tone: SubjectRail.Tone = .accent) -> some View {
        modifier(SubjectRail(shown: shown, tone: tone))
    }
}

// MARK: - A line that follows the pointer

// What the actions under the pointer cover, reported up to the one line its host draws.
// A long page holds many parts that can each be pointed at. One line moved between them
// carries the mark from part to part instead of blinking it off and on, and since it is
// drawn by the host, pointing at a part never redraws the part.
struct SubjectReach: Equatable {
    fileprivate var source: UUID
    // Nil until the view that tracks the pointer claims it.
    fileprivate var tone: SubjectRail.Tone?
    fileprivate var part: Anchor<CGRect>
    fileprivate var whole: Anchor<CGRect>?
    fileprivate var wide = false

    // Where the line stands, in its host's space.
    struct Target: Equatable {
        let source: UUID
        let tone: SubjectRail.Tone
        let wide: Bool
        let x: CGFloat
        let top: CGFloat
        let height: CGFloat

        // The line spans the part, or the whole it belongs to when the action is wide.
        // Either way it stands in the whole's gutter, so the parts of one thing share a
        // line and a part set in from the edge is not marked beside itself.
        init(source: UUID, tone: SubjectRail.Tone, wide: Bool, part: CGRect, whole: CGRect?) {
            let span = wide ? whole ?? part : part
            self.source = source
            self.tone = tone
            self.wide = wide
            x = (whole ?? part).minX - SubjectRail.gutter
            top = span.minY
            height = span.height
        }

        // The same reach as before, so any change is the page laying out again under it.
        func marksSame(as other: Target) -> Bool {
            source == other.source && wide == other.wide
        }
    }

    fileprivate func target(in proxy: GeometryProxy) -> Target? {
        guard let tone else { return nil }
        return Target(source: source, tone: tone, wide: wide,
                      part: proxy[part], whole: whole.map { proxy[$0] })
    }
}

private struct SubjectReachKey: PreferenceKey {
    static let defaultValue: SubjectReach? = nil

    static func reduce(value: inout SubjectReach?, nextValue: () -> SubjectReach?) {
        guard let next = nextValue() else { return }
        if next.tone != nil || value == nil { value = next }
    }
}

extension View {
    // Draws the line for every reach inside it. Put it on the page that holds the parts,
    // inside any scroll view, so the line scrolls with them. `paused` is for while a card
    // is open on the page and marks its own subject.
    func subjectReachRail(paused: Bool = false) -> some View {
        modifier(SubjectReachHost(paused: paused))
    }

    // Marks what the actions on this view cover. Pass the tone while the view is pointed
    // at or focused, and nil otherwise. `wide` is for an action that takes the whole this
    // view is a part of. Where two are nested, the inner one is the one marked.
    func subjectReach(_ tone: SubjectRail.Tone?, wide: Bool = false) -> some View {
        modifier(SubjectReachSource(tone: tone, wide: wide))
    }

    // The part of a reach that the line stands beside, when it is smaller than the view
    // that tracks the pointer, such as a bubble in a row as wide as the page.
    func subjectReachBody() -> some View {
        modifier(SubjectReachBody())
    }

    // The whole that the reaches inside it are parts of.
    func subjectReachWhole() -> some View {
        transformAnchorPreference(key: SubjectReachKey.self, value: .bounds) { reach, bounds in
            guard reach?.tone != nil, reach?.whole == nil else { return }
            reach?.whole = bounds
        }
    }
}

// Reads where the line would stand, for a test that lays a page out.
@MainActor
final class SubjectReachProbe {
    struct Line: Equatable {
        let x: CGFloat
        let top: CGFloat
        let height: CGFloat
    }

    var line: Line?
}

extension View {
    func probesSubjectReach(_ probe: SubjectReachProbe) -> some View {
        overlayPreferenceValue(SubjectReachKey.self) { reach in
            GeometryReader { proxy in
                let target = reach?.target(in: proxy)
                Color.clear.onChange(of: target, initial: true) { _, target in
                    probe.line = target.map { .init(x: $0.x, top: $0.top, height: $0.height) }
                }
            }
        }
    }
}

private struct SubjectReachSource: ViewModifier {
    let tone: SubjectRail.Tone?
    let wide: Bool

    @State private var id = UUID()

    func body(content: Content) -> some View {
        content.transformAnchorPreference(key: SubjectReachKey.self, value: .bounds) { reach, bounds in
            guard reach?.tone == nil else { return }
            // A body nobody claims goes no further, so the host hears only of the one
            // part that is pointed at.
            reach = tone.map {
                SubjectReach(source: id, tone: $0, part: reach?.part ?? bounds, wide: wide)
            }
        }
    }
}

private struct SubjectReachBody: ViewModifier {
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content.transformAnchorPreference(key: SubjectReachKey.self, value: .bounds) { reach, bounds in
            if reach == nil { reach = SubjectReach(source: id, part: bounds) }
        }
    }
}

private struct SubjectReachHost: ViewModifier {
    let paused: Bool

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(SubjectReachKey.self) { reach in
            GeometryReader { proxy in
                SubjectReachLine(target: reach?.target(in: proxy), paused: paused)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct SubjectReachLine: View {
    let target: SubjectReach.Target?
    let paused: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: SubjectReach.Target?
    @State private var visible = false
    // Counts the times the line has arrived from nothing. Each arrival is a new line, so
    // it draws from its own top rather than travelling from where the last one stood.
    @State private var arrival = 0
    @State private var leaving: Task<Void, Never>?

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let shown {
                DrawnRail(colour: shown.tone.colour)
                    .id(arrival)
                    .frame(width: SubjectRail.width, height: shown.height)
                    .offset(x: shown.x, y: shown.top)
                    .opacity(visible ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: target, initial: true) { _, target in
            if !paused { move(to: target) }
        }
        .onChange(of: paused) { _, paused in
            guard paused else { return move(to: target) }
            // A card's own line draws over a wide reach, in the same place. Waiting for it
            // means the mark is never seen to go and come back.
            leave(after: shown?.wide == true ? Motion.drawDuration : 0)
        }
        .onDisappear { leaving?.cancel() }
    }

    private func move(to target: SubjectReach.Target?) {
        guard let target else {
            // The wait carries the line across the gap between two parts.
            if leaving == nil { leave(after: Motion.railHandoff) }
            return
        }
        leaving?.cancel()
        leaving = nil
        guard visible, let shown else {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                self.shown = target
                arrival += 1
                visible = true
            }
            return
        }
        guard shown != target else { return }
        if shown.marksSame(as: target), shown.tone == target.tone {
            self.shown = target
        } else if reduceMotion {
            // The colour may fade. The line itself never slides or resizes.
            withAnimation(shown.marksSame(as: target) ? Motion.hover : nil) { self.shown = target }
        } else {
            withAnimation(Motion.control) { self.shown = target }
        }
    }

    private func leave(after delay: TimeInterval) {
        guard shown != nil, visible else { return }
        leaving?.cancel()
        leaving = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            leaving = nil
            withAnimation(Motion.leave) {
                visible = false
            } completion: {
                if !visible { shown = nil }
            }
        }
    }
}

// The line as it arrives: it draws from the top, or fades in whole under Reduce Motion.
private struct DrawnRail: View {
    let colour: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        SubjectRail.Line()
            .trim(from: 0, to: drawn || reduceMotion ? 1 : 0)
            .stroke(colour, style: SubjectRail.stroke)
            .opacity(drawn || !reduceMotion ? 1 : 0)
            .onAppear {
                withAnimation(reduceMotion ? Motion.hover : Motion.draw) { drawn = true }
            }
    }
}

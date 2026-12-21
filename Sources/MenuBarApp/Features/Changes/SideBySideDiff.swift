import AppKit
import SwiftUI
import StationCore

struct SideBySideDiff: View {
    let lines: [DiffLine]
    // The words picked out in each changed line, keyed by line id.
    var marks: [Int: [NSRange]] = [:]
    let expand: (String, DiffExpandDirection) -> Void
    // The language the file's code is coloured as, nil for plain text.
    var language: CodeLanguage? = nil
    // Where the file was before a rename, so the old column is coloured as what it was.
    var renamedFrom: String? = nil
    // What hangs under a row, keyed by the id of the diff line it follows: the review
    // comments placed there, and the comment being written if it is about those lines.
    var threads: [Int: AnyView] = [:]
    var picked: Set<String> = []
    // Lines added or removed after the reviewer last marked the file viewed, named by
    // DiffAnchor key.
    var fresh: Set<String> = []
    // A press on a line number, and whether shift was held. A diff with nowhere to send
    // comments leaves it out, and its numbers are plain text.
    var onLine: ((DiffAnchor, Bool) -> Void)?
    // A drag down the numbers, ending on another line of the same version.
    var onRange: ((DiffAnchor) -> Void)?
    // The thread to bring on screen. A new serial asks again for the same one.
    var reveal: DiffReveal?

    @State private var numberFrames: [DiffAnchor: CGRect] = [:]
    @State private var dragStart: DiffAnchor?
    @State private var dragEnd: DiffAnchor?
    // The lines a reveal washes in amber for a beat, and the wait before the wash fades.
    @State private var flashing: Set<String> = []
    @State private var flashFade: Task<Void, Never>?
    @State private var paint = SideBySidePaint()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let space = "sideBySideRows"

    var body: some View {
        paint.update(lines: lines, marks: marks, language: language,
                     oldLanguage: renamedFrom.map { CodeLanguage(path: $0) } ?? language)
        let covered = picked.union(dragged)
        return GeometryReader { geometry in
          ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(spacing: 0) {
                    ForEach(paint.rows) { row in
                        if let gap = row.left?.gap {
                            HStack {
                                ForEach([DiffExpandDirection.up, .all, .down], id: \.self) { direction in
                                    InlineLink(title: "Show context \(direction.rawValue)", size: Typography.Size.caption) {
                                        expand(gap.key, direction)
                                    }
                                }
                            }
                            .font(Typography.caption).padding(Space.md)
                        } else if row.left?.kind == .hunk || row.left?.kind == .meta || row.left?.kind == .section {
                            Text(row.left?.text ?? "").font(Typography.data)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(Space.sm)
                                .background(Theme.field)
                        } else {
                            HStack(alignment: .top, spacing: 0) {
                                cell(row.left, number: row.oldNumber, side: .old, covered: covered,
                                     anchor: anchor(row.left, side: .old, number: row.oldNumber))
                                cell(row.right, number: row.newNumber, side: .new, covered: covered,
                                     anchor: anchor(row.right, side: .new, number: row.newNumber))
                            }
                            ForEach(rowThreads(row), id: \.self) { id in
                                threads[id]
                                    .frame(maxWidth: min(760, geometry.size.width - 80), alignment: .leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.leading, 54).padding(.trailing, Space.lg).padding(.vertical, Space.sm)
                                    .background(Theme.field.opacity(0.5))
                                    .id(id)
                            }
                        }
                    }
                }
                .coordinateSpace(name: Self.space)
                .onPreferenceChange(NumberFrames.self) { numberFrames = $0 }
                .frame(width: max(760, geometry.size.width))
            }
            .onChange(of: reveal) { _, reveal in
                if let reveal {
                    withAnimation(reduceMotion ? nil : Motion.reveal) { proxy.scrollTo(reveal.line, anchor: .center) }
                    flash(reveal.flash)
                }
            }
            .onAppear {
                if let reveal { proxy.scrollTo(reveal.line, anchor: .center) }
            }
          }
        }
    }

    // A line's code, in syntax colours when its language is known, with the words that
    // changed picked out on its band. Each line is scanned on its own, as in the unified
    // view: a diff can start in the middle of anything, so carrying string or comment
    // state between lines would guess wrong as often as right.
    static func code(_ line: DiffLine?, marks: [Int: [NSRange]],
                     language: CodeLanguage? = nil) -> AttributedString {
        guard let line else { return AttributedString(" ") }
        let text = String(line.text.dropFirst())
        var result = AttributedString(text)
        if let language { result = CodeHighlight.highlight(text, language: language) }
        let tint = line.kind == .addition ? Theme.additionEmphasis : Theme.deletionEmphasis
        for mark in marks[line.id] ?? [] {
            guard let range = Range<String.Index>(mark, in: text),
                  let marked = Range<AttributedString.Index>(range, in: result) else { continue }
            result[marked].backgroundColor = tint
        }
        return result
    }

    // The lines wear amber for a beat, then let it go, as the unified diff's do. The wash
    // only fades, so it plays the same with Reduce Motion on.
    private func flash(_ keys: Set<String>) {
        guard !keys.isEmpty else { return }
        flashFade?.cancel()
        flashing = keys
        flashFade = Task {
            try? await Task.sleep(for: .seconds(Motion.revealDuration))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.reveal) { flashing = [] }
        }
    }

    // A context line is numbered on both sides but commented on in the new version, so
    // its left number is not a place to start one.
    private func anchor(_ line: DiffLine?, side: ReviewSide, number: Int?) -> DiffAnchor? {
        guard onLine != nil, let line, let number else { return nil }
        switch line.kind {
        case .addition where side == .new, .context where side == .new: return DiffAnchor(side: .new, line: number)
        case .deletion where side == .old: return DiffAnchor(side: .old, line: number)
        default: return nil
        }
    }

    private func rowThreads(_ row: DiffComparisonRow) -> [Int] {
        var ids = [row.left?.id, row.right?.id].compactMap { $0 }
        if ids.count == 2 && ids[0] == ids[1] { ids.removeLast() }
        return ids.filter { threads[$0] != nil }
    }

    // The lines a drag in progress covers, drawn picked out before it lets go.
    private var dragged: Set<String> {
        guard let dragStart, let dragEnd else { return [] }
        return DiffComments.keys(dragStart.extended(to: dragEnd))
    }

    @ViewBuilder private func number(_ number: Int?, anchor: DiffAnchor?) -> some View {
        let label = Text(number.map(String.init) ?? "").foregroundStyle(.secondary)
            .frame(width: 36, alignment: .trailing)
        if let anchor, let onLine {
            label
                .contentShape(Rectangle())
                .hoverFill(cornerRadius: Radius.tag)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: NumberFrames.self,
                                           value: [anchor: proxy.frame(in: .named(Self.space))])
                })
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                    .onChanged { value in
                        if dragStart == nil { dragStart = anchor; dragEnd = anchor }
                        if let over = numberFrames.first(where: {
                            $0.key.side == anchor.side && $0.value.minY <= value.location.y && value.location.y < $0.value.maxY
                        })?.key {
                            dragEnd = over
                        }
                    }
                    .onEnded { _ in
                        let start = dragStart ?? anchor
                        let end = dragEnd ?? anchor
                        dragStart = nil
                        dragEnd = nil
                        if end != start, let onRange {
                            onRange(start.extended(to: end))
                        } else {
                            onLine(start, NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false)
                        }
                    })
                .appTooltip("Comment on this line. Drag down the numbers or shift-click to cover more.")
                .accessibilityElement()
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Comment on \(anchor.label.lowercased())")
                .accessibilityAction { onLine(anchor, false) }
        } else {
            label
        }
    }

    // `covered` is the picked lines and any drag in progress.
    private func cell(_ line: DiffLine?, number: Int?, side: ReviewSide, covered: Set<String>,
                      anchor: DiffAnchor? = nil) -> some View {
        let isPicked = anchor.map { covered.contains(DiffComments.key($0)) } == true
        return HStack(alignment: .top, spacing: Space.md) {
            self.number(number, anchor: anchor)
            Text(line.map { String($0.text.prefix(1)) } ?? "").frame(width: 10)
            Text(paint.code(line, side: side))
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(Typography.code).padding(.vertical, Space.xxs).padding(.trailing, Space.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            if line == nil {
                Canvas { context, size in
                    var stripes = Path()
                    for x in stride(from: -size.height, to: size.width, by: 8) {
                        stripes.move(to: CGPoint(x: x, y: 0))
                        stripes.addLine(to: CGPoint(x: x + size.height, y: size.height))
                    }
                    context.stroke(stripes, with: .color(Theme.border), lineWidth: 3)
                }.background(Theme.field).clipped()
            }
        }
        .background(line?.kind == .addition ? Theme.addition.opacity(0.12) :
                    line?.kind == .deletion ? Theme.deletion.opacity(0.12) : line == nil ? Theme.field : .clear)
        .background(isPicked ? Theme.accent.opacity(0.16) : .clear)
        .background(anchor.map { flashing.contains(DiffComments.key($0)) } == true ? Theme.attention.opacity(0.22) : .clear)
        .overlay(alignment: .leading) {
            if anchor.map({ fresh.contains(DiffComments.key($0)) }) == true {
                Rectangle().fill(Theme.attention).frame(width: 3)
            }
        }
        .overlay(alignment: .trailing) { Hairline(Theme.border, axis: .vertical) }
        .accessibilityLabel(line == nil ? "No corresponding line" : line!.text)
    }
}

// The rows and their coloured code, worked out once per diff. Picking lines, dragging
// down the numbers and the reveal flash all draw the view again without changing any
// of it, and tokenizing every visible line on each of those passes makes a drag stutter.
@MainActor private final class SideBySidePaint {
    private(set) var rows: [DiffComparisonRow] = []
    private var lines: [DiffLine] = []
    private var marks: [Int: [NSRange]] = [:]
    private var coloured = false
    private var language: CodeLanguage?
    private var oldLanguage: CodeLanguage?
    private var code: [Key: AttributedString] = [:]

    private struct Key: Hashable {
        let id: Int
        let old: Bool
    }

    func update(lines: [DiffLine], marks: [Int: [NSRange]], language: CodeLanguage?,
                oldLanguage: CodeLanguage?) {
        guard lines != self.lines || marks != self.marks
                || language != self.language || oldLanguage != self.oldLanguage else { return }
        if lines != self.lines {
            rows = DiffComparisonRow.align(lines)
            coloured = DiffText.colours(lines)
        }
        self.lines = lines
        self.marks = marks
        self.language = language
        self.oldLanguage = oldLanguage
        code = [:]
    }

    // A context line sits in both columns and is only coloured twice when a rename
    // gives the two columns different languages.
    func code(_ line: DiffLine?, side: ReviewSide) -> AttributedString {
        guard let line else { return AttributedString(" ") }
        let old = side == .old && oldLanguage != language
        let key = Key(id: line.id, old: old)
        if let cached = code[key] { return cached }
        let result = SideBySideDiff.code(line, marks: marks,
                                         language: coloured ? (old ? oldLanguage : language) : nil)
        code[key] = result
        return result
    }
}

// Where each line number sits in the rows, so a drag can tell which number it is over.
private struct NumberFrames: PreferenceKey {
    static let defaultValue: [DiffAnchor: CGRect] = [:]
    static func reduce(value: inout [DiffAnchor: CGRect], nextValue: () -> [DiffAnchor: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

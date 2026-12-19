import AppKit
import SwiftUI
import StationCore

// MARK: - Data

// Always "+n" then "−n", in that order and those two colours, so a diff is recognised
// before it is read.
struct DiffPair: View {
    let added: Int
    let removed: Int
    var size: CGFloat = Typography.Size.caption
    var spacing: CGFloat = Space.xs
    var weight: Font.Weight = .semibold
    // The pair lies on a wash of colour and not on a card or the canvas.
    var onWash = false

    var body: some View {
        HStack(spacing: spacing) {
            // Verbatim, or a four-figure count is read as a localised number and comes
            // out grouped: +1,234 beside −86.
            Text(verbatim: "+\(added)").foregroundStyle(Theme.addition)
            Text(verbatim: "−\(removed)").foregroundStyle(onWash ? Theme.deletionTextOnWash : Theme.deletion)
        }
        .font(.mono(size, weight))
    }
}

// Lines added and removed as two short bars on a fixed length, measured on a scale the
// rows beside it share, for a list whose names take the room a `FileBarRow` gives its bar.
struct DiffBar: View {
    let added: Int
    let removed: Int
    // The line count that fills the whole length.
    let scale: Int
    var length: CGFloat = ReviewMetrics.receiptBarWidth

    var body: some View {
        let unit = length / CGFloat(max(scale, 1))
        HStack(spacing: Space.xxs) {
            if added > 0 { Capsule().fill(Theme.addition).frame(width: max(Space.xxs, unit * CGFloat(added))) }
            if removed > 0 { Capsule().fill(Theme.deletion).frame(width: max(Space.xxs, unit * CGFloat(removed))) }
        }
        .frame(width: length, height: Space.xs, alignment: .leading)
        .accessibilityHidden(true)
    }
}

// A small run of mono capitals on a quiet fill: a worktree badge, a git summary, the
// kind of thing that qualifies the name beside it. Its room and corners grow with the
// type, so the same chip carries a 13pt command part as well as a 9pt badge. A bordered
// one reads as a value rather than a state, which is what a command or an argument is.
// A chip holds its full width unless it `truncates`: then a value longer than the room it
// is given, such as a package name in a command, loses its middle rather than pushing the
// pane wider than the window. Only a chip that was cut offers its full text on hover, so
// the pointer never brings up a tooltip that repeats what is already shown.
struct MonoChip: View {
    let text: String
    var size: CGFloat = Typography.Size.micro
    var tint: Color? = nil
    var bordered = false
    var mono = true
    var truncates = false

    var body: some View {
        if truncates {
            ViewThatFits(in: .horizontal) {
                chip(fits: true)
                chip(fits: false).appTooltip(text)
            }
        } else {
            chip(fits: true)
        }
    }

    private func chip(fits: Bool) -> some View {
        Text(text)
            .font(mono ? .mono(size, .semibold) : .system(size: size, weight: .semibold))
            .kerning(mono ? 0.6 : 0)
            .foregroundStyle(tint ?? Color.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, size * 0.6)
            .padding(.vertical, size * 0.3)
            .surface(tint?.opacity(0.16) ?? Theme.field, cornerRadius: size * 0.5,
                     border: bordered ? Theme.border : .clear)
            .fixedSize(horizontal: fits, vertical: true)
    }
}

// One line of words that is cut with a tail when it runs out of room. Only a line that
// was cut offers its full text on hover, so the pointer never brings up a tooltip that
// repeats what is already shown. The font and colour come from the view around it.
struct CutLine: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(text).lineLimit(1).fixedSize()
            Text(text).lineLimit(1).truncationMode(.tail).appTooltip(text)
        }
    }
}

// A command and its arguments, one bordered chip per part. The parts wrap onto more lines,
// and one too long for a line of its own is cut in the middle, so a long package name
// cannot push the page wider than the window.
struct CommandChips: View {
    let parts: [String]
    var size: CGFloat = Typography.Size.body

    var body: some View {
        FlowRow(spacing: Space.sm) {
            // Keyed by place, since a command can repeat an argument.
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                MonoChip(text: part, size: size, bordered: true, truncates: true)
            }
        }
    }
}

// A MonoChip the person can take off, such as the LEAD mark on a picked project. The cross
// sits inside the chip so the mark and the way to drop it read as one thing.
struct RemovableChip: View {
    let text: String
    var size: CGFloat = Typography.Size.micro
    var tint: Color? = nil
    let removeLabel: String
    let onRemove: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: onRemove) {
            HStack(spacing: size * 0.4) {
                Text(text)
                    .font(.mono(size, .semibold))
                    .kerning(0.6)
                Image(systemName: "xmark")
                    .font(.system(size: size * 0.8, weight: .bold))
                    .opacity(hovering ? 1 : 0.6)
            }
            .foregroundStyle(tint ?? Color.secondary)
            .padding(.horizontal, size * 0.6)
            .padding(.vertical, size * 0.3)
            .surface((tint ?? Color.secondary).opacity(hovering ? 0.26 : 0.16), cornerRadius: size * 0.5,
                     border: .clear)
            .contentShape(RoundedRectangle(cornerRadius: size * 0.5))
            .fixedSize()
        }
        .buttonStyle(.plain)
        .onPointerHover { hovering = $0 }
        .motion(Motion.hover, value: hovering)
        .accessibilityLabel(removeLabel)
        .appTooltip(removeLabel)
    }
}

// Marks something the app offers before it is supported in full, such as an agent in
// beta. The same tint as a ChoiceBlock badge, so a BETA heading and a BETA chip match.
struct BetaChip: View {
    var body: some View {
        MonoChip(text: "BETA", size: Typography.Size.micro, tint: Theme.secret)
            .accessibilityLabel("Beta")
    }
}

// One changed file as a row of bars: its name, then a green bar for lines added and a red
// one for lines removed, both measured on the same scale as the other rows beside it, so
// the biggest change is seen first. A file outside what is picked keeps its grey bars and
// dims its name; one that comes into it draws its colour along the bar.
struct FileBarRow: View {
    let name: String
    let added: Int
    let removed: Int
    var lit = true
    // The line count that fills the whole bar, shared by every row in one list.
    var scale: Int
    var nameWidth: CGFloat = Self.nameWidth

    static let nameWidth: CGFloat = 168

    var body: some View {
        HStack(spacing: Space.md) {
            Text(name).font(Typography.data).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(lit ? Color.primary : Color.secondary)
                .frame(width: nameWidth, alignment: .leading)
            GeometryReader { proxy in
                let unit = proxy.size.width / CGFloat(max(scale, 1))
                HStack(spacing: Space.xxs) {
                    bar(width: max(added > 0 ? 2 : 0, unit * CGFloat(added)), colour: Theme.addition)
                    bar(width: max(removed > 0 ? 2 : 0, unit * CGFloat(removed)), colour: Theme.deletion)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 6)
            DiffPair(added: added, removed: removed, size: Typography.Size.micro)
                .opacity(lit ? 1 : 0.5)
                .fixedSize()
        }
        .motion(Motion.draw, value: lit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(added) added, \(removed) removed" + (lit ? "" : ", left out"))
    }

    private func bar(width: CGFloat, colour: Color) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Theme.border)
            Capsule().fill(colour).frame(width: lit ? width : 0)
        }
        .frame(width: width, height: 4)
    }
}

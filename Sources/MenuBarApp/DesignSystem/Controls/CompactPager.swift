import SwiftUI

struct PageWindow: Equatable {
    let total: Int
    let page: Int
    let last: Int
    let range: Range<Int>

    init(total: Int, page: Int, size: Int) {
        self.total = total
        last = max(1, (total + size - 1) / size)
        self.page = min(last, max(1, page))
        let start = (self.page - 1) * size
        range = start..<min(start + size, total)
    }

    var numbers: [Int] {
        guard last > 5 else { return Array(1...last) }
        let middle = min(max(2, page), last - 1)
        return [1] + Array(max(2, middle - 1)...min(last - 1, middle + 1)) + [last]
    }

    var reading: String {
        guard !range.isEmpty else { return "0 of 0" }
        let span = range.count == 1 ? "\(range.upperBound)" : "\(range.lowerBound + 1)–\(range.upperBound)"
        return "\(span) of \(total)"
    }
}

struct CompactPager: View {
    let window: PageWindow
    let items: String
    let compact: Bool
    let select: (Int) -> Void

    @Namespace private var marker
    @FocusState private var focused: Int?

    var body: some View {
        HStack(spacing: Space.xs) {
            Text("\(window.reading) \(items)")
                .font(compact ? Typography.caption : Typography.detail)
                .contentTransition(.numericText())
                .lineLimit(1)
            Spacer(minLength: 0)
            step(back: true)
            let numbers = window.numbers
            ForEach(Array(numbers.enumerated()), id: \.element) { index, number in
                if index > 0, number > numbers[index - 1] + 1 {
                    Text("…").accessibilityHidden(true)
                }
                let selected = number == window.page
                Button {
                    if !selected { turn(to: number) }
                } label: {
                    Text(verbatim: "\(number)")
                        .font(selected ? Typography.label : Typography.detail)
                        .foregroundStyle(selected ? Theme.accent : Color.secondary)
                        .frame(minWidth: compact ? ControlHeight.sm : ControlHeight.md)
                        .frame(height: ControlHeight.md)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: Radius.inset)
                                    .fill(Theme.selectionWash)
                                    .matchedGeometryEffect(id: "page", in: marker)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverLift()
                .focused($focused, equals: number)
                .overlay(FocusRingStroke(focused: focused == number))
                .accessibilityLabel("Page \(number) of \(window.last)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            step(back: false)
        }
        .font(Typography.detail)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .motion(Motion.control, value: window.page)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(items.capitalized) pages")
    }

    private func turn(to page: Int) {
        select(page)
        focused = page
    }

    private func step(back: Bool) -> some View {
        let label = back ? "Previous" : "Next"
        let destination = window.page + (back ? -1 : 1)
        let disabled = destination < 1 || destination > window.last
        return Button {
            turn(to: destination)
        } label: {
            HStack(spacing: Space.xs) {
                if back { Image(systemName: "chevron.left") }
                if !compact { Text(label) }
                if !back { Image(systemName: "chevron.right") }
            }
            .font(Typography.label)
            .padding(.horizontal, Space.md)
            .frame(height: ControlHeight.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
        .hoverLift()
        .controlFocusRing()
        .accessibilityLabel("\(label) page")
    }
}

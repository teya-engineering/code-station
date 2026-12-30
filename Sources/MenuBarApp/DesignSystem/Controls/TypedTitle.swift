import SwiftUI
import StationCore

// A heading that can be typed over, for a sheet that makes something and lets it be named
// on the way. At rest it is the heading alone with a faint pencil. A click turns it into
// a field of the same size with an underline that draws itself. Every keystroke is kept,
// so the sheet can go ahead at any point without the name being lost. Return finishes the
// name and leaves the next Return to the sheet. Escape puts back what was there before
// the click and leaves the next Escape to the sheet, so backing out of a name never
// throws away the rest of the sheet. Leaving it blank brings the heading back.
struct TypedTitle: View {
    let heading: String
    // What the empty field asks for, and what happens when nobody answers.
    let prompt: String
    let note: String
    var font: Font = Typography.title
    @Binding var text: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editing = false
    @State private var original = ""
    @State private var hovering = false
    @State private var underlined = false
    @State private var typedWidth: CGFloat = 0
    @FocusState private var focused: Bool

    private var shown: String { text.isBlank ? heading : text.trimmed }

    var body: some View {
        ZStack(alignment: .leading) {
            if editing {
                field.transition(.opacity)
            } else {
                label.transition(.opacity)
            }
        }
        .motion(editing ? Motion.reveal : Motion.leave, value: editing)
    }

    private var label: some View {
        Button {
            original = text
            editing = true
        } label: {
            HStack(spacing: Space.sm) {
                Text(shown)
                    .font(font)
                    .lineLimit(1)
                    .truncationMode(.tail)
                TitlePencil(hovering: hovering)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onPointerHover { hovering = $0 }
        .accessibilityLabel(shown)
        .accessibilityHint(prompt)
        .accessibilityAddTraits(.isHeader)
        .appTooltip(prompt)
        .onDisappear { hovering = false }
    }

    private var field: some View {
        HStack(spacing: Space.lg) {
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(.tertiary))
                .textFieldStyle(.plain)
                .font(font)
                .focused($focused)
                .onSubmit { focused = false }
                .onExitCommand {
                    text = original
                    focused = false
                }
                .accessibilityLabel(prompt)
                .background(alignment: .leading) {
                    Text(text.isEmpty ? prompt : text)
                        .font(font)
                        .lineLimit(1)
                        .hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { typedWidth = $0 }
                }
                .overlay(alignment: .bottomLeading) {
                    UnderlineShape()
                        .trim(from: 0, to: underlined ? 1 : 0)
                        .stroke(Theme.accent, lineWidth: RenameableTitleMetrics.underline)
                        .frame(width: typedWidth, height: RenameableTitleMetrics.underline)
                        .offset(y: Space.xs)
                        .motion(Motion.draw, value: underlined)
                        .motion(Motion.control, value: typedWidth)
                }
            if text.isBlank {
                Text(note)
                    .font(Typography.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .fixedSize()
                    .transition(reduceMotion ? .opacity : .fadeIn)
            }
        }
        .motion(Motion.control, value: text.isBlank)
        .onAppear { underlined = true }
        // A sheet drops a focus asked for before the field is in its window.
        .background { WindowArrival { focused = true } }
        .onChange(of: focused) { _, focused in
            guard !focused else { return }
            editing = false
            underlined = false
        }
    }
}

// The faint mark beside a title that says it can be typed over.
struct TitlePencil: View {
    let hovering: Bool

    var body: some View {
        Image(systemName: "pencil")
            .font(Typography.label)
            .foregroundStyle(hovering ? .secondary : .quaternary)
            .motion(Motion.hover, value: hovering)
            .accessibilityHidden(true)
    }
}

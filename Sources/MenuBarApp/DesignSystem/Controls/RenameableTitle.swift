import SwiftUI
import StationCore

enum RenameableTitleMetrics {
    static let minimumFieldWidth: CGFloat = 140
    static let maximumFieldWidth: CGFloat = 420
    static let underline: CGFloat = 1.5
}

// A header's name that renames the thing in place. At rest it is the name, with a pencil
// that slides in under the pointer. A click turns it into a field of the same size, with
// an underline that draws itself and a hint for the two keys. Return renames, Escape or a
// click away keeps the old name. An empty name shakes the field and says what to do.
struct RenameableTitle: View {
    let name: String
    var font: Font = Typography.title
    var tooltip: String? = nil
    // Each new value starts an edit, for a rename asked for somewhere else on the page.
    var editRequest = 0
    let onRename: (String) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editing = false
    @State private var draft = ""
    @State private var hovering = false
    @State private var underlined = false
    @State private var emptyTries = 0
    @State private var restWidth: CGFloat = 0
    @State private var draftWidth: CGFloat = 0
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            if editing {
                field
                    .transition(.opacity)
            } else {
                label
                    .transition(reduceMotion ? .opacity
                                : .asymmetric(insertion: .opacity.combined(with: .offset(y: Space.xs)),
                                              removal: .opacity))
            }
        }
        .motion(editing ? Motion.reveal : Motion.leave, value: editing)
        .onChange(of: editRequest) { if !editing { begin() } }
    }

    private var label: some View {
        Button(action: begin) {
            HStack(spacing: Space.sm) {
                Text(name)
                    .font(font)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .contentTransition(.opacity)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { restWidth = $0 }
                Image(systemName: "pencil")
                    .font(Typography.body.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .opacity(hovering ? 1 : 0)
                    .offset(x: hovering || reduceMotion ? 0 : -Space.xs)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onPointerHover { hovering = $0 }
        .motion(Motion.hover, value: hovering)
        .motion(Motion.reveal, value: name)
        .accessibilityLabel("Rename \(name)")
        .appTooltip(tooltip ?? "Rename")
    }

    private var isEmpty: Bool { emptyTries > 0 && draft.isBlank }

    private var field: some View {
        HStack(alignment: .center, spacing: Space.lg) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                TextField("Name", text: $draft)
                    .textFieldStyle(.plain)
                    .font(font)
                    .focused($focused)
                    .frame(width: fieldWidth)
                    .onSubmit(commit)
                    .onExitCommand(perform: cancel)
                    .accessibilityLabel("Name")
                    .background(alignment: .leading) {
                        Text(draft.isEmpty ? " " : draft)
                            .font(font)
                            .fixedSize()
                            .hidden()
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { draftWidth = $0 }
                    }
                UnderlineShape()
                    .trim(from: 0, to: underlined ? 1 : 0)
                    .stroke(isEmpty ? Theme.attention : Theme.accent,
                            lineWidth: RenameableTitleMetrics.underline)
                    .frame(width: fieldWidth, height: RenameableTitleMetrics.underline)
                    .motion(Motion.draw, value: underlined)
                    .motion(Motion.control, value: isEmpty)
            }
            .keyframeAnimator(initialValue: 0.0, trigger: emptyTries) { content, x in
                content.offset(x: x)
            } keyframes: { _ in
                let swing = reduceMotion ? 0 : Space.sm
                LinearKeyframe(-swing, duration: Motion.shakeDuration / 5)
                LinearKeyframe(swing, duration: Motion.shakeDuration / 5)
                LinearKeyframe(-swing / 2, duration: Motion.shakeDuration / 5)
                LinearKeyframe(swing / 3, duration: Motion.shakeDuration / 5)
                LinearKeyframe(0, duration: Motion.shakeDuration / 5)
            }
            hint
        }
        .onAppear { underlined = true }
        // A focus asked for before the field is in its window is dropped.
        .background { WindowArrival { focused = true } }
        .onChange(of: focused) { _, focused in
            // A click away keeps whatever is in the field when it is a name, and the old
            // name when it is not.
            guard !focused, editing else { return }
            if draft.isBlank { cancel() } else { commit() }
        }
    }

    private var hint: some View {
        Group {
            if isEmpty {
                Text("Type a name, or press esc to keep \(name)")
                    .foregroundStyle(Theme.attentionText)
            } else {
                Text("\(Text("↩").font(Typography.data)) to rename   \(Text("esc").font(Typography.data)) to keep the old name")
                    .foregroundStyle(.secondary)
            }
        }
        .font(Typography.caption)
        .lineLimit(1)
        .contentTransition(.opacity)
        .motion(Motion.control, value: isEmpty)
        .accessibilityLabel(isEmpty ? "The name is empty. Type a name, or press Escape to keep \(name)."
                                    : "Press Return to rename, or Escape to keep the old name.")
    }

    private var fieldWidth: CGFloat {
        min(RenameableTitleMetrics.maximumFieldWidth,
            max(RenameableTitleMetrics.minimumFieldWidth, restWidth, draftWidth + Space.md))
    }

    private func begin() {
        draft = name
        emptyTries = 0
        underlined = false
        editing = true
    }

    private func commit() {
        let typed = draft.trimmed
        guard !typed.isEmpty else {
            emptyTries += 1
            focused = true
            AccessibilityNotification.Announcement("Type a name, or press Escape to keep \(name).").post()
            return
        }
        editing = false
        if typed != name { onRename(typed) }
    }

    private func cancel() {
        editing = false
    }
}

struct UnderlineShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

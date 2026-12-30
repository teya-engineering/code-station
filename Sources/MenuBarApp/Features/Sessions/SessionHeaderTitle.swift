import AppKit
import SwiftUI
import StationCore

// The session's title on the header, with a faint pencil. A click turns it into a field
// to rename it in place. The draft is held by the pane rather than here, because the header is
// drawn in more than one fit and the pane can trade one for another mid-edit.
struct SessionHeaderTitle: View {
    let title: String
    let idealWidth: CGFloat
    @Binding var draft: SessionTitleDraft?
    let onRename: (String) -> Void

    @State private var hovering = false
    @FocusState private var focused: Bool

    // The field and the label share an inset, so the words stay where they were when
    // one swaps for the other and only the box around them arrives.
    private static let inset: CGFloat = 5

    var body: some View {
        // A stack rather than a group, so the motion sits on something that stays while
        // the two trade places. On a group it lands on each of them and the swap snaps.
        ZStack(alignment: .leading) {
            if draft != nil {
                field.transition(.opacity)
            } else {
                label.transition(.opacity)
            }
        }
        .motion(Motion.control, value: draft != nil)
    }

    private var field: some View {
        TextField("Session title", text: Binding(get: { draft?.text ?? "" },
                                                 set: { draft?.text = $0 }))
            .textFieldStyle(.plain)
            .font(Typography.body)
            .padding(.horizontal, Self.inset)
            .padding(.vertical, Space.xxs)
            .fieldSurface(cornerRadius: Radius.inset)
            // Laid out like the label, inset left out and at the same ideal width, so
            // opening the field never makes the header trade its fit for a narrower one
            // under the cursor.
            .padding(.horizontal, -Self.inset)
            .frame(minWidth: 0, idealWidth: idealWidth, maxWidth: 360, alignment: .leading)
            .focused($focused)
            .onSubmit(commit)
            .onExitCommand(perform: cancel)
            .onChange(of: focused) { _, isFocused in
                if !isFocused { commit() }
            }
            // A click on something that cannot take the keyboard, such as the transcript
            // or the empty header, leaves the field focused, so it is watched for here.
            .background(ClickOutsideWatcher(onClickOutside: commit))
            // A focus asked for before the field is in its window is dropped, and the typing
            // carries on in the message box.
            .background { WindowArrival { focused = true } }
    }

    private var label: some View {
        // A prompt cut to a line is a label rather than a heading, so it is drawn
        // as one: the same family, a step down in size, and a step back in
        // contrast from the name it qualifies.
        Button(action: startEditing) {
            HStack(spacing: Space.sm) {
                Text(title)
                    .font(Typography.body)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .changingName(title)
                TitlePencil(hovering: hovering)
            }
            // The pencil has a fixed width, so the pair is allowed to be cut to nothing
            // rather than hold the header open.
            .frame(minWidth: 0, alignment: .leading)
            .clipped()
            .padding(.horizontal, Self.inset)
            .padding(.vertical, Space.xxs)
            .hoverFill(cornerRadius: Radius.inset)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onPointerHover { hovering = $0 }
        .onDisappear { hovering = false }
        .appTooltip { Tooltip(title: title, subtitle: "Click to rename") }
        // The inset is drawn but not laid out, so the header sizes the title as bare
        // text. The title is the first thing the header gives up, and padded text
        // squeezed to nothing still asks for its padding and an ellipsis, which
        // pushed the header past the edge of the pane.
        .padding(.horizontal, -Self.inset)
        .frame(idealWidth: idealWidth, alignment: .leading)
        .accessibilityLabel(title)
        .accessibilityHint("Rename")
        .accessibilityAddTraits(.isHeader)
    }

    private func startEditing() {
        draft = SessionTitleDraft(original: title, text: title)
    }

    // Compared with the title the edit started from, not the one shown now. A generated
    // title can land while the field is open, and an untouched field must not put the
    // old prompt back over it.
    private func commit() {
        guard let draft else { return }
        self.draft = nil
        if draft.text.trimmed != draft.original { onRename(draft.text) }
    }

    private func cancel() {
        draft = nil
    }
}

struct SessionTitleDraft: Equatable {
    let original: String
    var text: String
}

// Watches presses through a local monitor rather than taking them, so whatever was
// clicked still gets the click.
private struct ClickOutsideWatcher: NSViewRepresentable {
    let onClickOutside: () -> Void

    func makeNSView(context: Context) -> WatcherView {
        let view = WatcherView()
        view.onClickOutside = onClickOutside
        return view
    }

    func updateNSView(_ view: WatcherView, context: Context) {
        view.onClickOutside = onClickOutside
    }

    static func dismantleNSView(_ view: WatcherView, coordinator: ()) { view.stop() }

    final class WatcherView: NSView {
        var onClickOutside: (() -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return stop() }
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, let window = self.window, event.window === window else { return }
                    let point = self.convert(event.locationInWindow, from: nil)
                    if !self.bounds.contains(point) { self.onClickOutside?() }
                }
                return event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

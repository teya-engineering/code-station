import AppKit
import SwiftUI
import StationCore

// MARK: - Fields

extension View {
    // The app's text field: no system chrome, a quiet fill and a hairline. Applied to a
    // TextField or a SecureField, so a form does not restate the recipe per field.
    func appTextField(size: CGFloat = Typography.Size.body,
                      cornerRadius: CGFloat = Radius.control) -> some View {
        textFieldStyle(.plain)
            .font(.system(size: size))
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.md)
            .fieldSurface(cornerRadius: cornerRadius)
    }

    // Shows a cursor while the pointer is over the view and puts the old one back when
    // it leaves, for a control sitting on a strip that shows a cursor of its own.
    func cursorOnHover(_ cursor: NSCursor) -> some View {
        onHover { inside in
            if inside { cursor.push() } else { NSCursor.pop() }
        }
    }
}

// The multi-line field, with the placeholder drawn over it. The placeholder takes no
// clicks, so the first click still lands in the editor. It is prose, so it checks spelling
// the way every other place a person writes does.
//
// The text is AppKit's, so SwiftUI's focus does not reach it. A form that moves focus into
// it, or wants it focused on arrival, passes `isFocused`.
struct AppTextEditor: View {
    @Binding var text: String
    let placeholder: String
    var minHeight: CGFloat = 80
    var isFocused: Binding<Bool>?

    init(text: Binding<String>, placeholder: String, minHeight: CGFloat = 80,
         isFocused: Binding<Bool>? = nil) {
        _text = text
        self.placeholder = placeholder
        self.minHeight = minHeight
        self.isFocused = isFocused
    }

    var body: some View {
        ProseEditor(text: $text, isFocused: isFocused, placeholder: placeholder)
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(minHeight: minHeight)
            .fieldSurface(cornerRadius: Radius.card)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(Typography.body)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, Space.lg)
                        .padding(.vertical, Space.md)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

// The editor inside AppTextEditor: a scrolling text view with no chrome of its own.
private struct ProseEditor: NSViewRepresentable {
    @Binding var text: String
    let isFocused: Binding<Bool>?
    let placeholder: String
    @Environment(\.isEnabled) var isEnabled
    @Environment(MenuPresenter.self) var menus: MenuPresenter?
    @Environment(AppSettings.self) var settings: AppSettings?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = FieldTextView()
        textView.delegate = context.coordinator
        textView.font = .systemFont(ofSize: Typography.Size.body)
        textView.textColor = .labelColor
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.configureProse()
        textView.string = text
        textView.setAccessibilityPlaceholderValue(placeholder)
        textView.onFocusChange = { [weak coordinator = context.coordinator] focused in
            coordinator?.focusChanged(focused)
        }

        let scrollView = NSScrollView()
        scrollView.documentView = textView
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.hasHorizontalScroller = false
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? FieldTextView else { return }
        context.coordinator.parent = self
        // Only when the text moved on its own. Text an input method is still building is
        // in the view but not yet in the binding, and writing over it would lose the key.
        if textView.string != text, !textView.hasMarkedText() {
            textView.string = text
        }
        textView.isEditable = isEnabled
        textView.textColor = isEnabled ? .labelColor : .disabledControlTextColor
        textView.checksSpelling = settings?.spellCheckEnabled ?? Preferences.spellCheckEnabled.fallback
        textView.onContextMenu = menus.map { menus in { entries, point in menus.show(entries, at: point) } }

        // Claimed once each time focus is asked for, never cleared from here: handing the
        // cursor back to nobody would leave the window without a first responder.
        if isFocused?.wrappedValue == true, isEnabled {
            if !context.coordinator.claimedFocus, let window = textView.window {
                context.coordinator.claimedFocus = true
                if window.firstResponder !== textView {
                    DispatchQueue.main.async { textView.window?.makeFirstResponder(textView) }
                }
            }
        } else {
            context.coordinator.claimedFocus = false
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ProseEditor
        var claimedFocus = false

        init(_ parent: ProseEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }

        func focusChanged(_ focused: Bool) {
            guard let binding = parent.isFocused else { return }
            // AppKit moves the first responder while SwiftUI may be partway through an
            // update, when state cannot change.
            DispatchQueue.main.async {
                if binding.wrappedValue != focused { binding.wrappedValue = focused }
            }
        }
    }

    final class FieldTextView: ProseTextView {
        var onFocusChange: ((Bool) -> Void)?

        override func becomeFirstResponder() -> Bool {
            let took = super.becomeFirstResponder()
            if took { onFocusChange?(true) }
            return took
        }

        override func resignFirstResponder() -> Bool {
            let gave = super.resignFirstResponder()
            if gave { onFocusChange?(false) }
            return gave
        }
    }
}

import SwiftUI
import StationCore

// What a pane says when it has nothing to show: no changes, no file picked, a folder that
// is not there any more. Centred in whatever room it is given.
struct PaneMessage<Mark: View, Action: View>: View {
    // Most panes show a plain symbol. One that has something to act out, such as a brush
    // that paints while a design is built, brings its own mark.
    @ViewBuilder let mark: Mark
    let title: String
    var detail: String
    var mono = false
    // An empty pane that names a way out should offer it here, so the sentence and the
    // button that carries it out are read in one place.
    @ViewBuilder let action: Action

    init(title: String, detail: String, mono: Bool = false,
         @ViewBuilder mark: () -> Mark, @ViewBuilder action: () -> Action) {
        self.mark = mark()
        self.title = title
        self.detail = detail
        self.mono = mono
        self.action = action()
    }

    var body: some View {
        VStack(spacing: Space.md) {
            mark
            Text(title).font(Typography.title)
            if !detail.isEmpty {
                Text(detail)
                    .font(mono ? Typography.data : Typography.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .frame(maxWidth: 420)
            }
            action
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PaneMessageIcon: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 26, weight: .light))
            .foregroundStyle(.secondary)
    }
}

extension PaneMessage where Mark == PaneMessageIcon {
    init(icon: String, title: String, detail: String, mono: Bool = false,
         @ViewBuilder action: () -> Action) {
        self.init(title: title, detail: detail, mono: mono,
                  mark: { PaneMessageIcon(name: icon) }, action: action)
    }
}

extension PaneMessage where Mark == PaneMessageIcon, Action == EmptyView {
    init(icon: String, title: String, detail: String, mono: Bool = false) {
        self.init(icon: icon, title: title, detail: detail, mono: mono) { EmptyView() }
    }
}

extension PaneMessage where Action == EmptyView {
    init(title: String, detail: String, mono: Bool = false, @ViewBuilder mark: () -> Mark) {
        self.init(title: title, detail: detail, mono: mono, mark: mark) { EmptyView() }
    }
}

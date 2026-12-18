import SwiftUI
import StationCore

// A shell on the other machine, in the open session's folder. It starts the first time the
// page opens and keeps running while other pages are shown, until the session is left.
struct RemoteTerminalView: View {
    @Environment(RemoteEngineLink.self) private var link
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var focused = true

    var body: some View {
        ZStack {
            if let terminal = link.terminal {
                TerminalScreen(surface: terminal.surface, isFocused: $focused)
                    .overlay(alignment: .bottom) {
                        if !terminal.isRunning {
                            ended(terminal)
                                .transition(.popover(reduceMotion: reduceMotion))
                        }
                    }
                    .motion(Motion.reveal, value: terminal.isRunning)
                    .transition(.fadeIn)
            } else {
                LoopSpinner()
                    .transition(.fadeIn)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .motion(Motion.reveal, value: link.terminal == nil)
        .task { if link.terminal == nil { link.openTerminal() } }
    }

    private func ended(_ terminal: RemoteTerminal) -> some View {
        HStack(spacing: Space.lg) {
            Text(terminal.exitStatus.map { "The shell ended with status \($0)." } ?? "The shell ended.")
                .font(Typography.detail)
                .foregroundStyle(.secondary)
            ActionButton(title: "Start a new shell", tone: .outlined, height: ControlHeight.md,
                         icon: "arrow.counterclockwise") {
                focused = true
                link.openTerminal()
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .cardSurface()
        .padding(Space.xl)
    }
}

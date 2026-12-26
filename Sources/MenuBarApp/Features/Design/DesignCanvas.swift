import SwiftUI
import StationCore

// What a canvas is showing: the design's files on disk, the screens they make up, and
// which one is on view. The agent writes those files behind the app's back and nothing
// announces the change, so whichever pane shows a design keeps one of these and polls it.
@MainActor
@Observable
final class DesignCanvas {
    private(set) var revision: DesignArtifactRevision?
    private(set) var manifest = DesignManifest.singleScreen
    private(set) var selectedScreenID = DesignScreen.canvas.id
    // Counted up to load the same files again.
    private(set) var reloadGeneration = 0

    var selectedScreen: DesignScreen? {
        manifest.screens.first { $0.id == selectedScreenID } ?? manifest.screens.first
    }

    func screenURL(in directory: URL) -> URL? {
        selectedScreen.flatMap { DesignManifest.safeURL(for: $0, in: directory) }
    }

    var screenMenu: [MenuEntry] {
        manifest.screens.map { screen in
            .item(screen.title, icon: screen.isTall ? "rectangle.portrait" : "rectangle",
                  checked: screen.id == selectedScreenID,
                  subtitle: screen.path) { self.select(screen.id) }
        }
    }

    // Which way the last change of screen went through the set, so the sheet and the name
    // can move the same way.
    private(set) var steppedForward = true

    // Moves to the screen before or after the one in view, stopping at either end.
    func step(by offset: Int) {
        let screens = manifest.screens
        guard let index = screens.firstIndex(where: { $0.id == selectedScreen?.id }) else { return }
        let next = index + offset
        guard screens.indices.contains(next) else { return }
        select(screens[next].id)
    }

    func reload() { reloadGeneration += 1 }

    func select(_ screenID: String) {
        let screens = manifest.screens
        guard let next = screens.firstIndex(where: { $0.id == screenID }), screenID != selectedScreenID else { return }
        let current = screens.firstIndex { $0.id == selectedScreenID } ?? 0
        steppedForward = next >= current
        selectedScreenID = screenID
    }

    func refresh(_ directory: URL) {
        show(DesignArtifactRevision.read(directory), DesignManifest.read(from: directory))
    }

    private func show(_ nextRevision: DesignArtifactRevision?, _ nextManifest: DesignManifest) {
        if nextRevision != revision { revision = nextRevision }
        if nextManifest != manifest {
            manifest = nextManifest
            if !manifest.screens.contains(where: { $0.id == selectedScreenID }) {
                selectedScreenID = manifest.screens.first?.id ?? DesignScreen.canvas.id
            }
        }
    }

    // Runs until it is cancelled, so it belongs in a task keyed on the directory.
    // Each look walks the whole folder, so it is done away from the window and only
    // what it found comes back.
    func watch(_ directory: URL) async {
        while !Task.isCancelled {
            let found = await Task.detached(priority: .utility) {
                (revision: DesignArtifactRevision.read(directory),
                 manifest: DesignManifest.read(from: directory))
            }.value
            guard !Task.isCancelled else { return }
            show(found.revision, found.manifest)
            do {
                try await Task.sleep(for: .milliseconds(400))
            } catch {
                return
            }
        }
    }
}

// The bar over a canvas: what the pane calls it on the left, and on the right the screen
// picker when the design has more than one screen, the pane's own tools, and a reload.
struct DesignCanvasBar<Leading: View, Tools: View>: View {
    let canvas: DesignCanvas
    @ViewBuilder let leading: Leading
    @ViewBuilder let tools: Tools

    var body: some View {
        HStack(spacing: Space.md) {
            leading
            Spacer(minLength: 10)
            if canvas.manifest.screens.count > 1 {
                ScreenSwitcher(canvas: canvas)
                    .fixedSize()
            }
            tools
            if canvas.revision != nil {
                GlyphButton(icon: "arrow.clockwise", side: ControlHeight.md, tint: Theme.accent) {
                    canvas.reload()
                }
                .appTooltip("Reload canvas")
                .accessibilityLabel("Reload canvas")
            }
        }
        .canvasBar()
    }
}

extension View {
    // The strip of tools over a page in the pane. A design's canvas and a running app both
    // sit under one, so they read as the same kind of page.
    func canvasBar() -> some View {
        padding(.horizontal, 14)
            .frame(height: DesignSplitLayout.barHeight)
            .background(Theme.card)
            .overlay(alignment: .bottom) {
                Hairline()
            }
    }
}

extension DesignScreen {
    // Taller than it is wide, the way a phone screen is.
    var isTall: Bool {
        guard let width, let height, width > 0, height > 0 else { return false }
        return height > width
    }

    var aspect: CGFloat {
        guard let width, let height, width > 0, height > 0 else { return 0 }
        return CGFloat(width) / CGFloat(height)
    }
}

// The screen in view, with its shape and its place in the set. A click opens the list of
// screens, and [ and ] step to the one before or after.
private struct ScreenSwitcher: View {
    let canvas: DesignCanvas

    @State private var keys = WindowKeyHandler()

    var body: some View {
        let screens = canvas.manifest.screens
        let index = screens.firstIndex { $0.id == canvas.selectedScreen?.id } ?? 0
        let title = canvas.selectedScreen?.title ?? "Screen"
        ScreenSwitcherPill(screen: canvas.selectedScreen, index: index, count: screens.count,
                           forward: canvas.steppedForward)
            .appMenu(matchWidth: false) { canvas.screenMenu }
            .appTooltip("Choose a screen. [ and ] step through them.")
            .accessibilityLabel("Screen: \(title), \(index + 1) of \(screens.count)")
            .background(WindowKeyAnchor(handler: keys))
            .onAppear {
                keys.start { event in
                    guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
                    switch event.charactersIgnoringModifiers {
                    case "[": canvas.step(by: -1); return true
                    case "]": canvas.step(by: 1); return true
                    default: return false
                    }
                }
            }
            .onDisappear { keys.stop() }
    }
}

// The pill apart from its menu, so it can read whether the menu it opened is its own.
// The name rolls the way the step went.
private struct ScreenSwitcherPill: View {
    let screen: DesignScreen?
    let index: Int
    let count: Int
    let forward: Bool

    @Environment(\.menuIsOpen) private var open
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Space.sm) {
            ArtboardGlyph(aspect: screen?.aspect ?? 0)
                .foregroundStyle(.secondary)
            Text(screen?.title ?? "Screen")
                .font(Typography.detail.weight(.semibold))
                .lineLimit(1)
                .id(screen?.id)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .opacity.combined(with: .offset(y: forward ? Space.md : -Space.md)),
                    removal: .opacity.combined(with: .offset(y: forward ? -Space.md : Space.md))))
            Text("\(index + 1) of \(count)")
                .font(.mono(Typography.Size.caption))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
                .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(index)))
            MenuChevron()
        }
        .padding(.horizontal, Space.md)
        .frame(height: ControlHeight.md)
        .clipped()
        .motion(Motion.reveal, value: screen?.id)
        .surface(open || hovering ? Theme.field : Theme.card, cornerRadius: Radius.control,
                 border: open ? Theme.accent.opacity(0.5) : Theme.border)
        .contentShape(Rectangle())
        .hoverLift(hovering)
        .onPointerHover { hovering = $0 }
        .motion(Motion.hover, value: hovering)
        .motion(Motion.reveal, value: open)
    }
}

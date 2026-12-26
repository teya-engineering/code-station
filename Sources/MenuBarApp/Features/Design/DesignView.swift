import AppKit
import SwiftUI
import StationCore

// A Design session's canvas and its tools, with the conversation floating over them.
struct DesignView: View {
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var appSettings
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let sessionID: UUID
    var onOpenImplementation: (() -> Void)? = nil

    @State private var canvas = DesignCanvas()
    @State private var composerFocused = false
    @State private var conversationExpanded = false
    @State private var conversationMinimized = false
    @State private var designEmpty = false
    @State private var selectionEnabled = false
    @State private var snapshotRequest: DesignSnapshotRequest?
    @State private var preparingHandoff = false
    @State private var implementationDraft: DesignImplementationDraft?
    @FocusState private var implementationFocused: Bool
    // When a prompt last left this composer, so the bubble it becomes can lift into place.
    @State private var promptSentAt: Date?
    @State private var designWindow = DesignWindow()
    // The note whose pin and card are lit, from hovering either.
    @State private var hotNote: UUID?
    // The note whose pin was just clicked, so the panel scrolls to its card.
    @State private var revealedNote: UUID?
    // Counted up when the pins should drop in again: the panel opening or the screen changing.
    @State private var pinDrops = 0
    // Counted up when a design's first version lands, for its one burst of confetti.
    @State private var firstLandings = 0
    // Ticked once a turn's "just now" has passed, so the small tab's resting line moves on.
    @State private var restingTick = 0

    var body: some View {
        if let session = store.session(sessionID),
           let artifactURL = store.designArtifactURL(for: session) {
            let directory = artifactURL.deletingLastPathComponent()
            canvasColumn(session, directory: directory)
            .onAppear {
                store.hold(sessionID, for: .open)
                AppNotifier.shared.clear(
                    sessionID: store.userFacingSessionID(for: sessionID))
                // A design that already exists is what the user came back to look at,
                // so the panel starts as a small tab instead of covering it.
                // With nothing on the canvas yet, the conversation is all there is to show,
                // so it fills the pane.
                canvas.refresh(directory)
                designEmpty = canvas.screenURL(in: directory) == nil
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    conversationExpanded = designEmpty
                    conversationMinimized = !designEmpty
                }
                composerFocused = designEmpty
            }
            .onChange(of: canvas.revision == nil || canvas.screenURL(in: directory) == nil) { _, empty in
                guard empty != designEmpty else { return }
                designEmpty = empty
                conversationMinimized = false
                conversationExpanded = empty
                if !empty, !reduceMotion { firstLandings += 1 }
            }
            // The first prompt folds the panel, so the sheet being built shows behind it.
            .onChange(of: promptSentAt) { _, sent in
                guard sent != nil, designEmpty else { return }
                conversationExpanded = false
            }
            .task(id: runner.lastTurnEnding(sessionID)?.ended) {
                try? await Task.sleep(for: .seconds(Self.justNow))
                if !Task.isCancelled { restingTick += 1 }
            }
            .onChange(of: canvas.selectedScreenID) {
                if runner.designOpinions.opinion(sessionID) != nil { pinDrops += 1 }
            }
            .onChange(of: runner.designOpinions.opinion(sessionID) == nil) { _, closed in
                if !closed { pinDrops += 1 }
            }
            .onDisappear {
                store.release(sessionID, for: .open)
                runner.forgetCanvasWidth(sessionID)
                designWindow.close()
            }
            .task(id: directory.path) { await canvas.watch(directory) }
        } else {
            PaneMessage(icon: "paintbrush.pointed",
                        title: "This Design session is gone",
                        detail: "Choose another session from the sidebar.")
        }
    }

    private var latestPromptID: UUID? {
        store.messages(of: sessionID).last(where: { $0.role == .user })?.id
    }

    // What the small tab says while the design agent works: a designer's words.
    static let designWords = ["Sketching", "Kerning", "Picking colours", "Nudging pixels", "Aligning",
                              "Shading", "Inking", "Laying out", "Spacing things out", "Trying layouts"]

    // How long after a turn the design still counts as just updated.
    static let justNow: TimeInterval = 60

    // What the small tab says over a design at rest. Just after a turn changed it, it says so.
    private var restingLine: FloatingConversationLayout.RestingLine {
        _ = restingTick
        let ended = runner.lastTurnEnding(sessionID)?.ended
        let fresh = ended.map { Date().timeIntervalSince($0) < Self.justNow } ?? false
        return .init(words: fresh ? "Updated just now. Hover to refine" : "Design ready. Hover to refine")
    }

    // MARK: - Composer

    private func composerPlaceholder(_ session: ChatSession) -> String {
        if runner.state(sessionID).isBusy {
            return runner.canSteer(sessionID) && appSettings.midTurnPromptDelivery == .now
                ? "Steer the running turn…" : "Queue what comes next…"
        }
        return store.messages(of: session.id).isEmpty ? "Describe what to design…" : "Refine this design…"
    }

    // MARK: - Canvas

    private func canvasColumn(_ session: ChatSession, directory: URL) -> some View {
        let implementation = store.implementationSessions(for: session.id).last
        let needsImplementationUpdate = implementation.map {
            designNeedsUpdate(session, implementation: $0, directory: directory)
        } ?? false
        let busy = runner.state(sessionID).isBusy
        return VStack(spacing: 0) {
            DesignCanvasBar(canvas: canvas) {
                if canvas.revision != nil {
                    Text(canvas.selectedScreen?.path ?? "index.html")
                        .font(Typography.data)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .appTooltip(canvas.screenURL(in: directory)?.path ?? directory.path)
                }
            } tools: {
                if canvas.revision != nil {
                    GlyphButton(icon: "scope", side: ControlHeight.md,
                                active: selectionEnabled, tint: Theme.accent) {
                        selectionEnabled.toggle()
                        // A pick lands in the composer, so the panel has to be open to show it.
                        if selectionEnabled { conversationMinimized = false }
                    }
                    .appTooltip(selectionEnabled
                        ? "Stop selecting canvas elements"
                        : "Select an element to refine")
                    .accessibilityLabel("Select an element to refine")

                    GlyphButton(icon: "arrow.up.left.and.arrow.down.right", side: ControlHeight.md,
                                active: designWindow.isOpen, tint: Theme.accent) {
                        openDesignWindow(session, directory: directory)
                    }
                    .appTooltip(designWindow.isOpen
                        ? "Bring design window to front"
                        : "Open design in a separate window")
                    .accessibilityLabel("Open design in a separate window")

                    if let implementation {
                        if onOpenImplementation == nil {
                            ActionButton(title: "Build", tone: .outlined,
                                         height: ControlHeight.md, size: Typography.Size.caption,
                                         icon: "arrow.right") {
                                openImplementation(implementation)
                            }
                        }

                        if needsImplementationUpdate {
                            ActionButton(
                                title: preparingHandoff ? "Preparing…" : "Update build",
                                tone: .green, height: ControlHeight.md, size: Typography.Size.caption,
                                icon: preparingHandoff ? "hourglass" : "arrow.triangle.2.circlepath") {
                                    implement()
                                }
                                .contentTransition(.interpolate)
                                .motion(Motion.reveal, value: preparingHandoff)
                                .disabled(preparingHandoff || busy)
                        } else {
                            HStack(spacing: Space.xs) {
                                CaseEndingMark(size: ControlHeight.xs * 0.7, landing: 1)
                                    .accessibilityHidden(true)
                                MonoChip(text: "BUILD UP TO DATE", size: Typography.Size.micro,
                                         tint: Theme.accent)
                            }
                            .transition(.fadeIn)
                        }
                    } else {
                        ActionButton(title: preparingHandoff ? "Preparing…" : "Implement",
                                     tone: .green, height: ControlHeight.md, size: Typography.Size.caption,
                                     icon: preparingHandoff ? "hourglass" : "hammer.fill") {
                            showImplementationDialog()
                        }
                        .focused($implementationFocused)
                        .contentTransition(.interpolate)
                        .motion(Motion.reveal, value: preparingHandoff)
                        .disabled(preparingHandoff || busy)
                    }
                }
            }

            HStack(spacing: 0) {
                GeometryReader { geometry in
                    let toolbarHeight = canvas.revision != nil && canvas.screenURL(in: directory) != nil
                        ? DesignWebView.toolbarHeight : 0
                    let workspace = CGSize(width: geometry.size.width,
                                           height: max(0, geometry.size.height - toolbarHeight))
                    let minimized = conversationMinimized && !designEmpty
                    let panelInset = FloatingConversationLayout.inset(in: workspace)
                    let bottomInset = minimized
                        ? min(panelInset, FloatingConversationLayout.minimizedBottomInset) : panelInset
                    // A sibling rather than an overlay of the canvas: an overlay is rebuilt each
                    // time the canvas switches between its placeholders and the page, which would
                    // throw away the composer, its focus and the transcript's scroll position.
                    ZStack(alignment: .bottom) {
                        canvasContent(session, directory: directory, busy: busy,
                                      sealed: implementation != nil && !needsImplementationUpdate)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                        if firstLandings > 0 {
                            Confetti(origin: CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 3))
                                .id(firstLandings)
                                .frame(width: geometry.size.width, height: geometry.size.height)
                                .accessibilityHidden(true)
                        }
                        DesignConversation(session: session, size: workspace,
                                           conversationExpanded: $conversationExpanded,
                                           conversationMinimized: $conversationMinimized,
                                           composerFocused: $composerFocused,
                                           promptSentAt: $promptSentAt,
                                           designEmpty: designEmpty,
                                           selectionEnabled: selectionEnabled,
                                           placeholder: composerPlaceholder(session),
                                           showsDesignAmbition: true,
                                           restingLine: designEmpty ? nil : restingLine,
                                           workingWords: Self.designWords)
                            .padding([.top, .horizontal], panelInset)
                            .padding(.bottom, bottomInset + toolbarHeight)
                            .motion(Motion.reveal, value: minimized)
                    }
                }
                if let opinion = runner.designOpinions.opinion(sessionID) {
                    opinionPanel(opinion)
                        .frame(width: 320)
                        .transition(.drawer(from: .trailing, reduceMotion: reduceMotion))
                }
            }
            .motion(Motion.reveal, value: runner.designOpinions.opinion(sessionID) == nil)
        }
    }

    @ViewBuilder
    private func canvasContent(_ session: ChatSession, directory: URL, busy: Bool,
                               sealed: Bool) -> some View {
        if let revision = canvas.revision, let url = canvas.screenURL(in: directory) {
            // The agent cannot see the canvas it draws into, so the canvas tells it how
            // much room there is.
            DesignWebView(url: url,
                          readAccessURL: directory,
                          screen: canvas.selectedScreen,
                          revision: revision,
                          reloadGeneration: canvas.reloadGeneration,
                          selectionEnabled: selectionEnabled,
                          snapshotRequest: snapshotRequest,
                          onSelection: selectElement,
                          onSnapshot: receiveSnapshot,
                          onViewport: { runner.recordCanvasWidth($0, for: sessionID) },
                          pins: pins,
                          hotPin: hotNote?.uuidString,
                          pinDrops: pinDrops,
                          onPin: { id in
                              hotNote = UUID(uuidString: id)
                              revealedNote = hotNote
                          },
                          onPinHover: { id in hotNote = id.flatMap(UUID.init(uuidString:)) },
                          desk: DesignDesk(title: canvas.selectedScreen?.title ?? "Canvas",
                                           wet: busy, sealed: sealed && !busy))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // A design that lands wipes in from where the blank sheet stood.
                .transition(reduceMotion ? .opacity : .opacity.animation(Motion.wash))
        } else if busy {
            BlankSheet(working: true) {
                PaneMessage(icon: "paintbrush.pointed",
                            title: "Building the design",
                            detail: "It appears here as soon as \(session.agent.title) writes it.")
            }
        } else {
            BlankSheet {
                PaneMessage(icon: "rectangle.on.rectangle.angled",
                            title: "Your design appears here",
                            detail: "Describe what to design in the prompt below.")
            }
        }
    }

    private func openDesignWindow(_ session: ChatSession, directory: URL) {
        designWindow.show(
            title: session.title,
            content: DesignWindowView(canvas: canvas,
                                      directory: directory,
                                      label: "Canvas",
                                      onClose: { designWindow.close() }))
    }

    private func selectElement(_ selection: DesignElementSelection) {
        runner.composer.editDraft(sessionID) { draft in
            let reference = selection.reference(at: "`\(selection.selector)`")
            if draft.text.isEmpty { draft.text = reference }
            else if !draft.text.contains(selection.selector) { draft.text += "\n\n" + reference }
        }
        snapshotRequest = DesignSnapshotRequest(purpose: .selection,
                                                rect: selection.rect.insetBy(dx: -8, dy: -8))
        conversationMinimized = false
        composerFocused = true
    }

    private func receiveSnapshot(_ image: NSImage?, request: DesignSnapshotRequest) {
        guard snapshotRequest?.id == request.id else { return }
        snapshotRequest = nil
        switch request.purpose {
        case .selection:
            guard let image, let attachment = Attachments.fromImage(image, prefix: "selection")
            else { return }
            runner.composer.attach([attachment], to: sessionID)
            composerFocused = true
        case .handoff:
            Task {
                await prepareHandoff(screenshot: image.flatMap(DesignArtifacts.pngData),
                                     additionalContext: request.additionalContext,
                                     settings: request.implementationSettings)
            }
        }
    }

    // MARK: - Second opinion

    // The notes on the screen in view, as pins. With one screen, a note that names no
    // screen it knows is still about this one.
    private var pins: [DesignPin] {
        guard let opinion = runner.designOpinions.opinion(sessionID) else { return [] }
        let current = canvas.selectedScreen?.id
        let known = Set(canvas.manifest.screens.map(\.id))
        return opinion.notes.enumerated().compactMap { index, note in
            let here = note.screen == current
                || (canvas.manifest.screens.count == 1 && note.screen.map { !known.contains($0) } == true)
            guard here, note.selector != nil || note.box != nil else { return nil }
            return DesignPin(id: note.id.uuidString, selector: note.selector, box: note.box,
                             severity: note.severity.rawValue, number: index + 1,
                             label: "Note \(index + 1), \(note.category): \(note.text)",
                             kept: note.status == .kept)
        }
    }

    private func opinionPanel(_ opinion: DesignOpinion) -> some View {
        let opinions = runner.designOpinions
        return DesignOpinionPanel(
            opinion: opinion, screens: canvas.manifest.screens, currentScreen: canvas.selectedScreen?.id,
            hotNote: $hotNote,
            revealedNote: $revealedNote,
            showScreen: { canvas.select($0) },
            keep: { opinions.keep($0, in: sessionID) },
            edit: { opinions.edit($0, text: $1, in: sessionID) },
            dismissNote: { opinions.dismiss($0, in: sessionID) },
            send: {
                let names = Array(NSOrderedSet(array: opinion.lanes.map(\.reviewer.agent.title))) as? [String] ?? []
                let text = DesignSecondOpinion.feedback(opinion.kept, screens: canvas.manifest.screens,
                                                        names: names.joined(separator: " and "))
                runner.send(text, sessionID: sessionID)
                opinions.markSent(count: opinion.kept.count, in: sessionID)
                promptSentAt = Date()
            },
            retry: { seat in
                guard let executable = runner.catalog.executable(for: seat.agent) else { return }
                opinions.retry(seat, executable: executable, in: sessionID)
            },
            stop: { opinions.stop($0, in: sessionID) },
            close: {
                hotNote = nil
                opinions.dismiss(sessionID)
            })
    }

    // MARK: - Implementation

    private func showImplementationDialog() {
        guard let session = store.session(sessionID) else { return }
        let draft = implementationDraft ?? DesignImplementationDraft(session: session, catalog: runner.catalog)
        implementationDraft = draft
        draft.reopen()
        dialogs.show(Dialog(
            title: "Implement this Design?",
            content: AnyView(DesignImplementationDialog(draft: draft, screens: canvas.manifest.screens) { settings in
                implement(additionalContext: draft.text, settings: settings)
            }),
            actions: [], onCancel: { implementationFocused = true },
            width: FormMetrics.dialogWidth, isModal: true,
            framesItself: true, fitsWindow: true, hugsContent: true, maximumHeight: .infinity,
            canDismiss: { !draft.isStarting }))
    }

    // Hands over the canvas as it is now. If an earlier handoff already saved these
    // exact files, that copy is approved again rather than saved a second time.
    private func implement(additionalContext: String? = nil,
                           settings: DesignImplementationSettings? = nil) {
        guard canvas.revision != nil, let session = store.session(sessionID) else {
            handoffFailed(.init(title: "Could not prepare the Design", message: "The Design is no longer available."), settings: settings)
            return
        }
        preparingHandoff = true
        let directory = store.designDirectory(for: session)
        if let saved = session.designRevisions
            .sorted(by: { $0.number > $1.number })
            .first(where: { DesignArtifacts.matchesLive($0, designDirectory: directory) }) {
            switch store.approveDesignRevision(saved.id, for: sessionID) {
            case .success(let approved):
                handOver(approved, additionalContext: additionalContext, settings: settings)
            case .failure(let failure):
                preparingHandoff = false
                handoffFailed(.init(title: "Could not prepare the Design", message: failure.message), settings: settings)
            }
            return
        }
        snapshotRequest = DesignSnapshotRequest(purpose: .handoff,
                                                additionalContext: additionalContext,
                                                implementationSettings: settings)
    }

    private func prepareHandoff(screenshot: Data?, additionalContext: String?,
                                settings: DesignImplementationSettings?) async {
        guard let session = store.session(sessionID) else {
            preparingHandoff = false
            handoffFailed(.init(title: "Could not prepare the Design", message: "The Design session is no longer available."), settings: settings)
            return
        }
        let revisions = await DesignHandoffLifecycle.sourceRevisions(for: session, store: store)
        switch store.approveDesign(sessionID, screenshot: screenshot,
                                   sourceRevisions: revisions, promptID: latestPromptID) {
        case .failure(let failure):
            preparingHandoff = false
            handoffFailed(.init(title: "Could not prepare the Design", message: failure.message), settings: settings)
        case .success(let revision):
            handOver(revision, additionalContext: additionalContext, settings: settings)
        }
    }

    private func handOver(_ revision: DesignRevision, additionalContext: String?,
                          settings: DesignImplementationSettings?) {
        preparingHandoff = false
        if let implementation = store.implementationSessions(for: sessionID).last {
            guard settings == nil else {
                handoffFailed(.init(title: "Implementation already exists", message: "Open Build to continue the existing implementation."), settings: settings)
                return
            }
            switch DesignHandoffLifecycle.sendLatestDesign(
                to: implementation.id, store: store, runner: runner) {
            case .success:
                store.append(ChatMessage(role: .system, text: "Sent the design to Build."),
                             to: sessionID)
            case .failure(let failure):
                handoffFailed(failure, settings: settings)
            }
        } else {
            switch DesignHandoffLifecycle.startImplementation(
                sessionID, revision: revision, additionalContext: additionalContext, settings: settings,
                store: store, runner: runner) {
            case .success:
                implementationDraft?.finish()
                if settings != nil { dialogs.dismiss() }
                implementationDraft = nil
                onOpenImplementation?()
            case .failure(let failure):
                handoffFailed(failure, settings: settings)
            }
        }
    }

    private func handoffFailed(_ failure: DesignHandoffLifecycle.Failure,
                               settings: DesignImplementationSettings?) {
        if settings != nil {
            implementationDraft?.finish(failure)
        } else {
            dialogs.show(.notice(failure.title, message: failure.message))
        }
    }

    private func designNeedsUpdate(_ design: ChatSession, implementation: ChatSession,
                                   directory: URL) -> Bool {
        if store.designHasUpdated(for: implementation) { return true }
        guard let revisionID = implementation.handedOffDesignRevisionID,
              let revision = design.designRevisions.first(where: { $0.id == revisionID }) else {
            return true
        }
        let handedOff = DesignArtifacts.materialsDirectory(revision, designDirectory: directory)
        return DesignArtifactRevision.read(directory) != DesignArtifactRevision.read(handedOff)
    }

    private func openImplementation(_ implementation: ChatSession) {
        if let onOpenImplementation {
            onOpenImplementation()
        } else {
            store.selectSession(implementation.id)
        }
    }
}

struct DesignElementSelection: Equatable {
    let selector: String
    let tag: String
    let text: String
    let rect: CGRect
}

struct DesignSnapshotRequest: Equatable {
    enum Purpose: Equatable { case handoff, selection }

    let id = UUID()
    let purpose: Purpose
    var rect: CGRect?
    var additionalContext: String?
    var implementationSettings: DesignImplementationSettings?
}

// The sheet that waits on the desk before a design exists. While the first design is
// being built it tries out rough layouts, so the wait shows work rather than an empty
// page. Whatever it holds, such as a caption, sits over the sheet.
private struct BlankSheet<Caption: View>: View {
    var working = false
    @ViewBuilder let caption: Caption

    var body: some View {
        GeometryReader { geometry in
            let room = CGSize(width: max(0, geometry.size.width - DeskMargins.desk.sides * 2),
                              height: max(0, geometry.size.height - DeskMargins.desk.top - DeskMargins.desk.bottom))
            let width = min(room.width, room.height * 1.6)
            let height = width / 1.6
            ZStack {
                DeskDots(origin: .zero, scale: 1)
                SketchLoop(active: working)
                    .frame(width: width, height: height)
                    .background(Theme.card.opacity(0.7))
                    .dashedSlot(Theme.dotOff, cornerRadius: Radius.tag)
                    .position(x: geometry.size.width / 2,
                              y: DeskMargins.desk.top + room.height / 2)
                caption
                    .position(x: geometry.size.width / 2,
                              y: DeskMargins.desk.top + room.height / 2)
            }
        }
    }
}

import SwiftUI
import StationCore

struct SwarmHandover: View {
    let data: SwarmRunData
    let swarms: SwarmStore
    let viewInChat: (() -> Void)?
    let end: () -> Void

    @Environment(DialogPresenter.self) private var dialogs
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var settings
    @Environment(\.showExternalNote) private var note
    @FocusState private var actionFocused: Bool
    @State private var submitting = false

    private typealias M = HandoverMetrics
    private var swarm: Swarm { data.swarm }
    private var review: SwarmReview { data.playback.review }
    private var delivered: Bool { swarm.handedBackAt != nil }
    private var sending: Bool { submitting || swarms.handingBack.contains(swarm.id) }
    private var verifiers: [SwarmCanvasSeat] { data.seats.filter { $0.role == .verifier } }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < M.compact
            let short = geo.size.height < M.shortPane
            let stacked = geo.size.width < M.columns
            let inset = stacked ? Space.xl : M.gutter
            let width = max(0, min(M.width, geo.size.width - inset * 2))
            let gap = compact ? Space.lg : short ? Space.xl : Space.pane
            let hasDetails = review.loading || review.readFailure != nil || !review.projects.isEmpty || !verifiers.isEmpty
            let split = !stacked && hasDetails
            ScrollView {
                VStack(alignment: .leading, spacing: gap) {
                    header(compact: width < SwarmCanvasMetrics.compact)
                    if !delivered, let failure = review.deliveryFailure {
                        Text(failure).font(Typography.body).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).warningCard()
                            .transition(.fadeIn)
                    }
                    SwarmHandoverMap(data: data, short: short, show: show, chat: chat)
                    let layout = split ? AnyLayout(HStackLayout(alignment: .top, spacing: gap))
                        : AnyLayout(VStackLayout(spacing: gap))
                    layout {
                        report(compact: compact, short: short)
                        if hasDetails {
                            details
                                .frame(width: split ? max(M.details, (width - gap) * M.detailsShare) : nil)
                        }
                    }
                    .frame(minHeight: split ? max(0, geo.size.height - (short ? M.shortMap : M.map)
                        - gap * 5 - ControlHeight.xl - ControlHeight.sm) : nil, alignment: .top)
                    footer
                }
                .frame(width: width)
                .padding(.vertical, short ? Space.xl : Space.pane)
                .frame(maxWidth: .infinity)
                .motion(Motion.reveal, value: review.loading)
                .motion(Motion.reveal, value: review.deliveryFailure)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Handover for \(swarm.label)")
        .accessibilityIdentifier("swarm-handover")
    }

    private func header(compact: Bool) -> some View {
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.md))
            : AnyLayout(HStackLayout(spacing: Space.md))
        let blocker = review.blocker(for: swarm, in: swarms)
        let state = delivered ? "Handed back" : sending ? "Handing back…" :
            blocker == nil ? "Ready to hand back" : "Pending"
        let action = delivered ? "View in chat" : sending ? "Handing back…" :
            review.deliveryFailure == nil ? "Hand back to chat" : "Retry handover"
        return layout {
            HStack(spacing: Space.lg) {
                Text("Handover").font(compact ? Typography.display : Typography.heading)
                    .accessibilityAddTraits(.isHeader)
                Label(state, systemImage: delivered ? "checkmark.circle" : "clock")
                    .font(Typography.label)
                    .foregroundStyle(delivered ? Theme.addition : Theme.attentionText)
                    .padding(.horizontal, Space.lg).padding(.vertical, Space.xs)
                    .background(delivered ? Theme.approvedWash : Theme.attentionWash, in: Capsule())
                    .contentTransition(.opacity)
                Spacer(minLength: 0)
            }
            HStack(spacing: Space.md) {
                ActionButton(title: "Activity", count: data.log.events.count, tone: .outlined,
                             height: ControlHeight.xl, icon: "waveform.path.ecg") {
                    data.playback.showingActivity = true
                }
                .controlFocusRing().appTooltip("Show activity and coordinator conversation")
                .accessibilityLabel("Activity, \(counted(data.log.events.count, "event"))")
                .accessibilityIdentifier("swarm-show-activity")
                if compact { Spacer(minLength: 0) }
                if sending && !delivered { LoopSpinner(size: Typography.Size.body) }
                ActionButton(title: action, tone: .green, height: ControlHeight.xl,
                             icon: delivered ? "bubble.left.and.bubble.right" : "arrow.turn.up.left") {
                    if delivered { chat() } else { handBack() }
                }
                .focused($actionFocused)
                .overlay(FocusRingStroke(focused: actionFocused))
                .disabled(!delivered && (sending || blocker != nil))
                .appTooltip(delivered ? "Show the handover in chat" : review.impact(of: swarm))
                .accessibilityHint(delivered ? "Reveals the handover in this session" : blocker ?? review.impact(of: swarm))
                .accessibilityIdentifier(delivered ? "swarm-view-in-chat" : "swarm-hand-back")
            }
        }
        .motion(Motion.control, value: state)
        .onChange(of: delivered) { _, done in if done { actionFocused = true } }
    }

    private func report(compact: Bool, short: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.md) {
                data.seats.first { $0.role == .coordinator }?.head(ControlHeight.lg)
                Text("Coordinator report").font(Typography.title).accessibilityAddTraits(.isHeader)
                if !compact, let date = swarm.report?.date {
                    Text(date, format: .dateTime.hour().minute()).font(Typography.detail).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let report = swarm.report {
                    CopyButton(size: Typography.Size.body, onCopy: { note("Report copied", "checkmark") }) { report.text }
                        .padding(Space.sm).controlFocusRing()
                        .appTooltip("Copy report").accessibilityLabel("Copy report")
                    GlyphButton(icon: "arrow.up.left.and.arrow.down.right") { show(.report) }
                        .controlFocusRing().appTooltip("Expand report").accessibilityLabel("Expand report")
                        .accessibilityIdentifier("swarm-read-report")
                }
            }
            .frame(minHeight: short ? Theme.subHeaderHeight : Theme.headerHeight)
            Hairline()
            if let report = swarm.report {
                SwarmReportBody(report: report)
                    .padding(.top, short ? Space.lg : Space.pane)
            } else {
                missingReport.padding(.top, Space.pane)
            }
        }
        .padding(.horizontal, compact ? Space.xl : Space.xxxl)
        .padding(.bottom, short ? Space.xl : Space.xxxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardSurface(cornerRadius: Radius.floating)
    }

    private var missingReport: some View {
        let busy = runner.isBusy(swarm.id)
        let available = swarm.coordinator.map { runner.catalog.isAvailable($0.agent) } == true
        return VStack(alignment: .leading, spacing: Space.lg) {
            Text("The coordinator wrote no report.").font(Typography.body)
            if !delivered {
                if !review.projects.isEmpty {
                    Text("Handing back now gives the session only the diff.")
                        .font(Typography.body).foregroundStyle(Theme.warningText)
                }
                ActionButton(title: busy ? "Waiting for the coordinator…" : "Ask for a report",
                             tone: .outlined, icon: "doc.text") {
                    guard available, !runner.isBusy(swarm.id) else { return }
                    runner.send("Write your report with swarm_report: what the swarm did, what was decided and why, "
                        + "and what is left open. Then end your turn.", sessionID: swarm.id)
                    data.playback.showingActivity = true
                }
                .disabled(!available || busy || sending)
                .controlFocusRing()
                .accessibilityIdentifier("swarm-ask-report")
                if !available {
                    Text("The coordinator's agent is unavailable.").font(Typography.detail).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            if review.loading || review.readFailure != nil || !review.projects.isEmpty {
                changes.padding(.horizontal, Space.pane).padding(.bottom, Space.xl)
                if !verifiers.isEmpty { Hairline() }
            }
            ForEach(verifiers) { seat in
                verification(seat).padding(.horizontal, Space.pane).padding(.bottom, Space.xl)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardSurface(cornerRadius: Radius.floating)
    }

    private var changes: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.md) {
                Image(systemName: "plus.forwardslash.minus").foregroundStyle(Theme.accent)
                Text("Changes").font(Typography.title).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if !review.files.isEmpty {
                    InlineLink(title: "View diff", icon: "chevron.right") { show(.diff()) }
                        .controlFocusRing().appTooltip("View full diff")
                        .accessibilityIdentifier("swarm-view-diff")
                }
            }
            .frame(height: Theme.subHeaderHeight)
            if let error = review.readFailure ?? review.projects.compactMap(\.note).first {
                Text(error).font(Typography.detail).warningCard()
                InlineLink(title: "Retry", icon: "arrow.clockwise") { review.refresh += 1 }
            } else if review.loading && review.projects.isEmpty {
                GhostBar().accessibilityLabel("Reading changes")
            }
            ForEach(review.projects) { project in
                if review.projects.count > 1 {
                    Text(project.range.project).font(Typography.label)
                }
                SwarmChangeSummary(project: project, note: note)
                Hairline().padding(.vertical, Space.xs)
                ForEach(project.files) { file in
                    Button { show(.diff(root: project.id, file: file.id)) } label: {
                        HStack(spacing: Space.md) {
                            let kind = (file.path as NSString).pathExtension.lowercased()
                            Image(systemName: kind == "swift" ? "swift" : FileTree.symbol(forKind: kind))
                                .foregroundStyle(kind == "swift" ? Theme.agentClaudeCode : Theme.accent)
                            Text(file.fileName).font(Typography.body).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            SwarmFileCounts(file: file)
                            Image(systemName: "chevron.right").font(Typography.micro).foregroundStyle(.secondary)
                        }
                        .frame(height: ControlHeight.lg)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hoverFill().controlFocusRing()
                    .appTooltip(file.path).accessibilityHint("Opens the diff for \(file.path)")
                }
            }
        }
    }

    private func verification(_ seat: SwarmCanvasSeat) -> some View {
        let verdict = swarm.verdict(from: seat.id)
        let signed = verdict?.kind == .signOff
        let state = signed ? "Signed off" : verdict == nil ? "No verdict" : "Problem"
        return VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.md) {
                Image(systemName: "checkmark.shield").foregroundStyle(Theme.accent)
                Text("Verification").font(Typography.title).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { show(.member(seat)) } label: {
                    Label(state, systemImage: signed ? "checkmark" : "exclamationmark.circle")
                        .font(Typography.label)
                        .foregroundStyle(signed ? Theme.addition : Theme.attentionText)
                        .padding(.horizontal, Space.md).padding(.vertical, Space.xs)
                        .background(signed ? Theme.approvedWash : Theme.attentionWash, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain).hoverLift().controlFocusRing()
            }
            .frame(height: Theme.subHeaderHeight)
            if let verdict {
                Text(verbatim: verdict.text).scaledText(Typography.Size.body).textSelection(.enabled)
                    .lineSpacing(Space.xs).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Hairline()
            HStack(spacing: Space.sm) {
                seat.head(ControlHeight.sm)
                Text("\(verdict == nil ? "Verifier" : "Reviewed by") \(seat.agent.title)")
                    .font(Typography.detail)
                Spacer(minLength: 0)
                InlineLink(title: signed ? "View sign-off" : "View evidence", tint: seat.tint.ink) {
                    show(.member(seat))
                }
                .controlFocusRing().appTooltip("View verification evidence")
            }
        }
    }

    private var footer: some View {
        HStack(alignment: .top, spacing: Space.md) {
            Image(systemName: "arrow.triangle.branch").foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(review.impact(of: swarm)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).contentTransition(.opacity)
                if !delivered, !sending, !review.loading, review.readFailure == nil,
                   let reason = review.blocker(for: swarm, in: swarms), !review.projects.isEmpty || swarm.report != nil {
                    Text(reason).foregroundStyle(Theme.attentionText)
                }
            }
            .font(Typography.detail).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            InlineLink(title: "End swarm…", tint: Theme.deletion, icon: "trash", action: end)
                .disabled(sending).controlFocusRing()
                .appTooltip("Review what ending this swarm removes")
                .accessibilityIdentifier("swarm-room-end")
        }
    }

    private func show(_ evidence: SwarmEvidence) {
        evidence.show(data, in: dialogs, settings: settings)
    }

    private func chat() {
        if delivered, let viewInChat { viewInChat() } else { show(.chat) }
    }

    private func handBack() {
        guard !sending, review.blocker(for: swarm, in: swarms) == nil else { return }
        let ranges = review.projects.map(\.range)
        submitting = true
        review.deliveryFailure = nil
        Task {
            defer { submitting = false }
            switch await swarms.handBack(swarm.id, reviewed: ranges) {
            case .success:
                note("Handed back to the chat", "checkmark")
                VoiceOver.announce("Handed back to the chat")
            case .failure(let failure):
                review.deliveryFailure = failure.message
                review.refresh += 1
                VoiceOver.announce(failure.message)
            }
        }
    }
}

struct SwarmReportBody: View {
    let report: Swarm.Report

    var body: some View {
        let parts = report.summary.split(separator: "\n", maxSplits: 1)
        VStack(alignment: .leading, spacing: Space.xl) {
            if let first = parts.first {
                Text(ReviewText.attributed(String(first))).scaledSerif(Typography.Size.display)
                    .accessibilityAddTraits(.isHeader)
            }
            if parts.count > 1 { prose(String(parts[1]).trimmed) }
            if let decisions = report.decisions?.nilIfBlank {
                section("Decisions", decisions)
            }
            if let findings = report.findings?.nilIfBlank {
                section("Findings", findings)
            }
            if let open = report.open?.nilIfBlank {
                Spacer(minLength: 0)
                HStack(alignment: .top, spacing: Space.md) {
                    Image(systemName: "flag").foregroundStyle(Theme.attentionText)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Follow-up").font(Typography.label).foregroundStyle(Theme.attentionText)
                        prose(open)
                    }
                }
                .padding(Space.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.attentionWash, in: RoundedRectangle(cornerRadius: Radius.control))
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func section(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title).scaledText(Typography.Size.body, .semibold).accessibilityAddTraits(.isHeader)
            prose(body)
        }
    }

    private func prose(_ text: String) -> some View {
        ReviewText(text: text, size: Typography.Size.body).lineSpacing(Space.xs)
    }
}

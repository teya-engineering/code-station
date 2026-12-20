import SwiftUI
import StationCore

// The Handover stop of a room: the coordinator's report, what the swarm changed and what
// its verifier said. The band over the room hands the result back, so this page only has
// to be read.
struct SwarmHandover: View {
    let data: SwarmRunData
    let swarms: SwarmStore
    let end: () -> Void

    @Environment(DialogPresenter.self) private var dialogs
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var settings
    @Environment(\.showExternalNote) private var note

    private var swarm: Swarm { data.swarm }
    private var review: SwarmReview { data.playback.review }
    private var delivered: Bool { swarm.handedBackAt != nil }
    private var sending: Bool { swarms.handingBack.contains(swarm.id) }
    private var verifiers: [SwarmCanvasSeat] { data.seats.filter { $0.role == .verifier } }

    var body: some View {
        SwarmPageFrame { fit in page(fit) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Handover for \(swarm.label)")
            .accessibilityIdentifier("swarm-handover")
    }

    private func page(_ fit: SwarmPageFit) -> some View {
        let hasDetails = review.loading || review.readFailure != nil || !review.projects.isEmpty || !verifiers.isEmpty
        // Side by side, the two cards stand as tall as the pane, so the page has one foot.
        let tall: CGFloat? = fit.stacked || !hasDetails ? nil : max(0, fit.height - ControlHeight.sm - fit.gap)
        return VStack(alignment: .leading, spacing: fit.gap) {
            if !delivered, let failure = review.deliveryFailure {
                Text(failure).font(Typography.body).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).warningCard()
                    .transition(.fadeIn)
            }
            fit.columns {
                report(compact: fit.compact, short: fit.short)
                if hasDetails {
                    details.frame(width: fit.side)
                }
            }
            .frame(minHeight: tall, alignment: .top)
            footer
        }
        .motion(Motion.reveal, value: review.loading)
        .motion(Motion.reveal, value: review.deliveryFailure)
    }

    // How the handover stands, on the report it hands over.
    private var state: some View {
        let blocker = review.blocker(for: swarm, in: swarms)
        let words = delivered ? "Handed back" : sending ? "Handing back…" :
            blocker == nil ? "Ready to hand back" : "Pending"
        return Label(words, systemImage: delivered ? "checkmark.circle" : "clock")
            .font(Typography.label)
            .foregroundStyle(delivered ? Theme.addition : Theme.attentionText)
            .lineLimit(1)
            .padding(.horizontal, Space.lg).padding(.vertical, Space.xs)
            .background(delivered ? Theme.approvedWash : Theme.attentionWash, in: Capsule())
            .contentTransition(.opacity)
            .motion(Motion.control, value: words)
            .appTooltip(delivered || sending ? nil : blocker)
            .accessibilityLabel("Handover, \(words)")
            .accessibilityIdentifier("swarm-handover-state")
    }

    private func report(compact: Bool, short: Bool) -> some View {
        let written = swarm.report.map { "written at \($0.date.formatted(date: .omitted, time: .shortened))" }
        return SwarmPageCard(title: "Coordinator report", note: written, compact: compact, short: short) {
            data.seats.first { $0.role == .coordinator }?.head(ControlHeight.lg)
        } tools: {
            if !compact { state }
            if let report = swarm.report {
                CopyButton(size: Typography.Size.body, onCopy: { note("Report copied", "checkmark") }) { report.text }
                    .padding(Space.sm).controlFocusRing()
                    .appTooltip("Copy report").accessibilityLabel("Copy report")
                GlyphButton(icon: "arrow.up.left.and.arrow.down.right") { show(.report) }
                    .controlFocusRing().appTooltip("Expand report").accessibilityLabel("Expand report")
                    .accessibilityIdentifier("swarm-read-report")
            }
        } content: {
            VStack(alignment: .leading, spacing: Space.xl) {
                if compact { state }
                if let report = swarm.report {
                    SwarmReportBody(report: report)
                } else {
                    missingReport
                }
            }
        }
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
                    data.playback.showRun()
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

    // The band says what handing back does. The way to end the swarm stays at the foot of
    // the page that closes it.
    private var footer: some View {
        HStack(spacing: Space.md) {
            Spacer(minLength: 0)
            InlineLink(title: "End swarm…", tint: Theme.deletion, icon: "trash", action: end)
                .disabled(sending).controlFocusRing()
                .appTooltip("Review what ending this swarm removes")
                .accessibilityIdentifier("swarm-room-end")
        }
        .frame(height: ControlHeight.sm)
    }

    private func show(_ evidence: SwarmEvidence) {
        evidence.show(data, in: dialogs, settings: settings)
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

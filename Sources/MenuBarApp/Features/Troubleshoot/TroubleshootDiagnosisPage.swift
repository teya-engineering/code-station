import SwiftUI
import UniformTypeIdentifiers
import StationCore

// The diagnosis put into words that leave the app: the report as Markdown, how long the
// case took, and the request that opens the fix. All of it is built from what the board
// already shows.
enum TroubleshootReport {
    // From the brief going out to the diagnosis being written.
    static func took(_ session: ChatSession, _ found: TroubleshootCase, messages: [ChatMessage]) -> TimeInterval? {
        guard let diagnosedAt = found.diagnosedAt,
              let sentAt = session.troubleshootBrief?.sentAt ?? messages.first(where: { $0.role == .user })?.date
        else { return nil }
        return max(0, diagnosedAt.timeIntervalSince(sentAt))
    }

    static func summary(took: TimeInterval?, evidence: Int) -> String {
        let pieces = "from \(counted(evidence, "piece")) of evidence"
        guard let took else { return "Found \(pieces)" }
        return "Found in \(TroubleshootClock.elapsed(took)), \(pieces)"
    }

    static func markdown(title: String, place: String?, window: String?, took: TimeInterval?,
                         found: TroubleshootCase) -> String {
        guard let diagnosis = found.diagnosis else { return "" }
        var lines = ["# Diagnosis: \(title)", ""]
        let facts = [place.map { "Where: \($0)" }, window.map { "When: \($0)" },
                     summary(took: took, evidence: found.evidence.count)].compactMap { $0 }
        lines += [facts.joined(separator: " · "), "", "## Root cause", "", diagnosis.cause]
        if let detail = diagnosis.detail { lines += ["", detail] }

        if !diagnosis.chain.isEmpty {
            lines += ["", "## How it leads to the problem", ""]
            for figure in diagnosis.chain {
                let piece = found.evidence(named: figure.evidence).map { " (evidence \($0.number))" } ?? ""
                lines.append("- **\(figure.value)** \(figure.label)\(piece)")
            }
        }

        let restsOn = found.restsOn
        if !restsOn.isEmpty {
            lines += ["", "## Rests on", ""]
            for piece in restsOn {
                lines.append("\(piece.number). \(piece.kindWord): \(piece.title) - \(piece.reading)")
            }
        }

        let ruledOut = found.ruledOutRows
        if !ruledOut.isEmpty {
            lines += ["", "## Ruled out", ""]
            for row in ruledOut {
                lines.append("- **\(row.title)**" + (row.why.map { ": \($0)" } ?? ""))
            }
        }

        if !diagnosis.nextSteps.isEmpty {
            lines += ["", "## Next steps", ""]
            for (index, step) in diagnosis.nextSteps.enumerated() {
                lines.append("\(index + 1). **\(step.title)**" + (step.detail.map { " - \($0)" } ?? ""))
                if let command = step.command {
                    lines += ["", "   ```", "   \(command)", "   ```", ""]
                }
            }
        }

        if let confidence = diagnosis.confidence {
            lines += ["", "How sure: \(confidence.word.lowercased())."
                + (diagnosis.confidenceWhy.map { " \($0)" } ?? "")]
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // What goes in Chat's field at the hand-off. The agent was told to only read, so the
    // request has to say that this is over before it asks for a change.
    static func fixRequest(_ diagnosis: TroubleshootDiagnosisSpec) -> String {
        var parts = ["You no longer have to only read: you may now edit files in this project."]
        if let fix = diagnosis.nextSteps.first(where: \.isFix) {
            parts.append("Draft this fix: \(fix.title)." + (fix.detail.map { " \($0)" } ?? ""))
        } else {
            parts.append("Draft the fix for the cause you found: \(diagnosis.cause)")
        }
        parts.append("Keep the change small, and do not deploy, roll back or change anything outside this project.")
        return parts.joined(separator: "\n\n")
    }
}

// The third step of a case: the answer as a report. The cause in one sentence, the figures
// that tie it to the harm, the evidence it rests on, what was ruled out, and what to do
// next. Every figure and every ruled-out row opens the evidence behind it on the board.
struct TroubleshootDiagnosisPage: View {
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(ProjectStore.self) private var store

    let session: ChatSession
    let found: TroubleshootCase
    let diagnosis: TroubleshootDiagnosisSpec
    let note: TransientNote
    let openEvidence: (TroubleshootCase.Evidence) -> Void
    let ask: (String) -> Void
    // Drafts the fix in Chat, or opens Chat once the hand-off has happened.
    let fix: () -> Void

    @State private var width: CGFloat = 0

    private var handedOff: Bool { session.troubleshootHandedOffAt != nil }

    private var took: TimeInterval? {
        TroubleshootReport.took(session, found, messages: store.messages(of: session.id))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                causeCard
                if width >= CaseMetrics.columns {
                    HStack(alignment: .top, spacing: Space.xl) {
                        VStack(alignment: .leading, spacing: Space.xl) {
                            nextStepsCard
                        }
                        VStack(alignment: .leading, spacing: Space.xl) {
                            ruledOutCard
                            shareCard
                        }
                        .frame(width: CaseMetrics.reportSide)
                    }
                } else {
                    nextStepsCard
                    ruledOutCard
                    shareCard
                }
            }
            .frame(maxWidth: CaseMetrics.reportWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(Space.xxxl)
            .padding(.bottom, FloatingConversationLayout.minimizedListGutter)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    // MARK: - The cause

    private var causeCard: some View {
        let restsOn = found.restsOn
        return VStack(alignment: .leading, spacing: Space.lg) {
            HStack(spacing: Space.md) {
                Text("ROOT CAUSE").capsText().foregroundStyle(Theme.accent)
                Spacer(minLength: Space.sm)
                Text(TroubleshootReport.summary(took: took, evidence: found.evidence.count))
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
            }
            Text(diagnosis.cause)
                .font(Typography.display)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let detail = diagnosis.detail {
                Text(TroubleshootBriefPage.marked(detail))
                    .font(Typography.body)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !diagnosis.chain.isEmpty {
                chain
            }
            if !restsOn.isEmpty {
                Hairline()
                VStack(alignment: .leading, spacing: Space.md) {
                    Text("RESTS ON").capsText().foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: CaseMetrics.stubColumn), spacing: Space.md)],
                              alignment: .leading, spacing: Space.md) {
                        ForEach(restsOn) { piece in
                            EvidenceStub(number: piece.number, icon: piece.icon, kind: piece.kindWord,
                                         title: piece.title, reading: piece.reading,
                                         thumbnail: piece.sparkline) {
                                openEvidence(piece)
                            }
                            .appTooltip("Open this evidence on the board")
                        }
                    }
                }
            }
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(cornerRadius: Radius.floating)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Root cause")
    }

    // The figures in the order the cause leads to the harm, each one joined to the next.
    private var chain: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: Space.md) { figures(arrows: true) }
            VStack(alignment: .leading, spacing: Space.md) { figures(arrows: false) }
        }
    }

    @ViewBuilder
    private func figures(arrows: Bool) -> some View {
        ForEach(Array(diagnosis.chain.enumerated()), id: \.offset) { index, figure in
            if arrows, index > 0 {
                Image(systemName: "arrow.right")
                    .font(Typography.label)
                    .foregroundStyle(.tertiary)
                    .frame(height: Typography.Size.figure)
                    .accessibilityHidden(true)
            }
            FigureTile(figure: figure, evidence: found.evidence(named: figure.evidence), open: openEvidence)
        }
    }

    // MARK: - Ruled out

    @ViewBuilder private var ruledOutCard: some View {
        let rows = found.ruledOutRows
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: Space.lg) {
                cardHead("Ruled out", "Checked and set aside")
                VStack(alignment: .leading, spacing: Space.md) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        let piece = found.evidence(named: row.evidence)
                        HStack(alignment: .top, spacing: Space.md) {
                            CaseMark(state: .ruledOut).padding(.top, Space.xxs)
                            VStack(alignment: .leading, spacing: Space.xxs) {
                                Text(row.title).font(Typography.body.weight(.semibold))
                                if let why = row.why {
                                    Text(why)
                                        .font(Typography.detail)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                if let piece {
                                    InlineLink(title: "\(piece.kindWord) \(piece.number)", icon: piece.icon) {
                                        openEvidence(piece)
                                    }
                                    .accessibilityLabel("Open evidence \(piece.number) on the board")
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .accessibilityElement(children: .contain)
                    }
                }
            }
            .padding(Space.card)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        }
    }

    // MARK: - Next steps

    private var nextStepsCard: some View {
        let steps = diagnosis.nextSteps
        return VStack(alignment: .leading, spacing: Space.lg) {
            cardHead("Next steps", steps.count > 1 ? "In this order" : "For you to take")
            if steps.isEmpty {
                Text("The agent named no next step. Ask it what it would do first.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: Space.md) {
                    Text("\(index + 1)")
                        .font(Typography.label)
                        .frame(width: CaseMetrics.stepNumber, height: CaseMetrics.stepNumber)
                        .background(Circle().fill(Theme.field))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Space.sm) {
                        Text(step.title).font(Typography.body.weight(.semibold))
                        if let detail = step.detail {
                            Text(TroubleshootBriefPage.marked(detail))
                                .font(Typography.detail)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let command = step.command {
                            commandRow(command)
                        }
                        if step.isFix { fixButton }
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Step \(index + 1): \(step.title)")
            }
            // A diagnosis that marks no step as the fix still ends in one, so the way out
            // of read-only is always on the page.
            if !steps.contains(where: \.isFix) {
                Hairline()
                HStack(spacing: Space.md) {
                    Text(handedOff ? "The fix is being drafted in Chat."
                                   : "The agent is told to only read here. The fix is drafted in Chat.")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Space.sm)
                    fixButton
                }
            }
        }
        .padding(Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private var fixButton: some View {
        ActionButton(title: handedOff ? "Open Chat" : "Draft the fix in Chat",
                     tone: handedOff ? .outlined : .green, height: ControlHeight.md,
                     icon: handedOff ? "bubble.left.and.bubble.right" : nil, action: fix)
            .fixedSize()
    }

    // The command is for the person to run. Nothing in Troubleshoot runs it.
    private func commandRow(_ command: String) -> some View {
        HStack(spacing: Space.md) {
            Text(command)
                .font(Typography.code)
                .textSelection(.enabled)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.sm)
            CopyButton(onCopy: { note.show("Copied the command", icon: "doc.on.doc") }) { command }
                .accessibilityLabel("Copy the command")
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fieldSurface()
    }

    // MARK: - Share

    private var shareCard: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            cardHead("Share", "The diagnosis with its evidence")
            FlowRow(spacing: Space.md) {
                ActionButton(title: "Copy as Markdown", tone: .outlined, height: ControlHeight.md,
                             icon: "doc.on.doc") {
                    Pasteboard.copy(markdown)
                    note.show("Copied the diagnosis as Markdown", icon: "doc.on.doc")
                }
                ActionButton(title: "Export report…", tone: .outlined, height: ControlHeight.md,
                             icon: "doc.text", action: export)
            }
            if let confidence = diagnosis.confidence {
                Hairline()
                HStack(alignment: .top, spacing: Space.md) {
                    HStack(spacing: Space.xxs) {
                        ForEach(1...3, id: \.self) { bar in
                            Capsule()
                                .fill(bar <= confidence.rawValue ? Theme.accent : Theme.field)
                                .frame(width: CaseMetrics.sureBar.width, height: CaseMetrics.sureBar.height)
                        }
                    }
                    .padding(.top, Space.xs)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text("How sure: \(confidence.word.lowercased()).")
                            .font(Typography.body.weight(.semibold))
                        if let why = diagnosis.confidenceWhy {
                            Text(why)
                                .font(Typography.detail)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
            InlineAskButton(title: "Ask about the diagnosis") {
                ask("About the diagnosis: ")
            }
        }
        .padding(Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private var markdown: String {
        let place = session.troubleshootEnvironment.map { name in
            TroubleshootEnvironment.all.first { $0.name == name }?.title ?? name
        }
        return TroubleshootReport.markdown(title: session.title, place: place,
                                           window: session.troubleshootTimeWindow, took: took, found: found)
    }

    private func export() {
        guard let url = FilePicker.saveFile(suggestedName: "diagnosis.md", prompt: "Export",
                                            message: "Save the diagnosis and its evidence as Markdown.",
                                            types: [UTType(filenameExtension: "md") ?? .plainText]) else { return }
        do {
            try markdown.write(to: url, atomically: true, encoding: .utf8)
            note.show("Exported \(url.lastPathComponent)", icon: "doc.text")
        } catch {
            dialogs.show(.notice("Could not export the report", message: error.localizedDescription))
        }
    }

    private func cardHead(_ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
            Text(title).font(Typography.title)
            Text(detail)
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

// One figure of the chain: the number, what it counts, and the evidence it is read off.
// With evidence behind it, the whole tile opens that evidence on the board.
private struct FigureTile: View {
    let figure: TroubleshootDiagnosisSpec.Figure
    let evidence: TroubleshootCase.Evidence?
    let open: (TroubleshootCase.Evidence) -> Void

    @State private var hovering = false

    var body: some View {
        if let evidence {
            Button { open(evidence) } label: {
                tile.contentShape(RoundedRectangle(cornerRadius: Radius.control))
            }
            .buttonStyle(.plain)
            .hoverLift(hovering)
            .onPointerHover { hovering = $0 }
            .appTooltip("Open evidence \(evidence.number) on the board")
            .accessibilityLabel("\(figure.value) \(figure.label)")
            .accessibilityHint("Opens evidence \(evidence.number) on the board")
        } else {
            tile
                .accessibilityElement(children: .combine)
        }
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(figure.value)
                .font(.serif(Typography.Size.figure))
                .foregroundStyle(figure.isBad ? AnyShapeStyle(Theme.deletion) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(figure.label)
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let evidence {
                HStack(spacing: Space.xs) {
                    Image(systemName: evidence.icon)
                    Text("\(evidence.kindWord) \(evidence.number)")
                }
                .font(Typography.caption)
                .foregroundStyle(Theme.accent)
            }
        }
        .padding(Space.md)
        .frame(minWidth: CaseMetrics.figureWidth, maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.control).fill(hovering ? Theme.field : Color.clear))
        .motion(Motion.hover, value: hovering)
    }
}

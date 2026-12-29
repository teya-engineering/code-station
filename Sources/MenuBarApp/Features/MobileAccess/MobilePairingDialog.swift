import SwiftUI
import StationCore

// Where pairing a phone has got to, as the dialog tells it.
enum PairingPhase: Equatable {
    // Nothing is shared yet.
    case off
    // Sharing could not start, most often because the Mac is on no network.
    case failed
    // The code is on screen. `takeover` is a second phone being shown the code while the
    // first is still on it.
    case code(takeover: Bool)
    // A phone is on the code, so the code is hidden.
    case live
    // The phone dropped and the code still works, so it comes back on its own.
    case away

    var pose: PairingStagePose {
        switch self {
        case .off: .mark
        case .failed: .faded
        case .code: .code
        case .live: .live
        case .away: .away
        }
    }

    // One pane per phase. A second phone's code has a pane of its own, so its words come
    // in like any other change.
    var pane: String {
        switch self {
        case .off: "off"
        case .failed: "failed"
        case .code(let takeover): takeover ? "takeover" : "code"
        case .live: "live"
        case .away: "away"
        }
    }

    static func of(_ share: MobileShare?, showingAgain: Bool, failed: Bool) -> PairingPhase {
        guard let share else { return failed ? .failed : .off }
        if share.isConnected { return showingAgain ? .code(takeover: true) : .live }
        if share.isAway { return showingAgain ? .code(takeover: false) : .away }
        return .code(takeover: false)
    }
}

// Time left on a code as a clock reads it: minutes and seconds, with hours in front once
// there are any.
enum PairingClock {
    static func text(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds.rounded(.up)))
        let hours = whole / 3600, minutes = whole % 3600 / 60, rest = whole % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }

    static func reading(until end: Date) -> (Date, Date) -> String {
        { end, now in text(end.timeIntervalSince(now)) }
    }
}

// The pairing dialog: the stage with the mark or the code on the left, what is going on
// and what to do about it on the right, and the buttons along the foot. It draws the whole
// card, since its footer changes with the phase.
struct MobilePairingDialog: View {
    @Environment(MobileAccessController.self) private var mobileAccess
    @Environment(AppSettings.self) private var settings
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(ProjectStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showingAgain = false
    @State private var starting = false
    @State private var noNetwork = false
    @State private var failure: String?
    @State private var refusals = 0
    @State private var linkCopied = false
    @State private var copyNote: Task<Void, Never>?

    private var share: MobileShare? { mobileAccess.share }

    private var phase: PairingPhase {
        .of(share, showingAgain: showingAgain, failed: noNetwork || failure != nil)
    }

    private var lifetime: MobilePairingLifetime { settings.mobilePairingLifetime }

    var body: some View {
        let phase = phase
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: Space.xxxl) {
                PairingStage(pose: phase.pose,
                             artwork: CodeArtwork.of(share?.url),
                             address: share.flatMap(Self.address),
                             link: share?.url,
                             expiresAt: mobileAccess.expiresAt,
                             lifetime: lifetime.duration == nil ? nil : TimeInterval(lifetime.rawValue),
                             onCopy: noteCopied)
                column(phase)
                    .id(phase.pane)
                    .frame(maxWidth: .infinity, minHeight: PairingMetrics.columnHeight, alignment: .topLeading)
                    .padding(.top, Space.xxs)
            }
            // The panes push their last row down with a spacer. Left free, that spacer
            // takes the whole window's height and the card grows with it.
            .fixedSize(horizontal: false, vertical: true)
            Hairline()
                .padding(.top, Space.xl)
            footer(phase)
                .padding(.top, Space.xl)
        }
        .padding(Space.xxl)
        .background(Theme.card)
        .overlay(alignment: .topTrailing) {
            GlyphButton(icon: "xmark", side: PairingMetrics.closeButton, bare: true) { dialogs.dismiss() }
                .accessibilityLabel("Close")
                .padding(PairingMetrics.closeInset)
        }
        .onChange(of: share?.connectionID) { showingAgain = false }
        .onChange(of: share == nil) { _, gone in
            if gone { showingAgain = false }
        }
        .onExitCommand { dialogs.dismiss() }
    }

    private static func address(of share: MobileShare) -> String? {
        guard let host = share.url.host() else { return nil }
        return share.url.port.map { "\(host):\($0)" } ?? host
    }

    // MARK: - The right column

    @ViewBuilder
    private func column(_ phase: PairingPhase) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            switch phase {
            case .off, .failed: offPane(failed: phase == .failed)
            case .code(let takeover): codePane(takeover: takeover)
            case .live: livePane
            case .away: awayPane
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(Typography.display)
            .lineSpacing(PairingMetrics.headingLine - Typography.Size.display - 4)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.trailing, PairingMetrics.headingTrailing)
            .padding(.bottom, Space.md)
            .accessibilityAddTraits(.isHeader)
            .arrives(after: 0, rising: PairingMetrics.paneRise)
    }

    private func paragraph(_ text: String, row: Int = 1) -> some View {
        Text(text)
            .font(Typography.body)
            .foregroundStyle(.secondary)
            .lineSpacing(PairingMetrics.readingLine - Typography.Size.body - 3)
            .fixedSize(horizontal: false, vertical: true)
            .arrives(after: Motion.paneStagger * Double(row), rising: PairingMetrics.paneRise)
    }

    @ViewBuilder
    private func offPane(failed: Bool) -> some View {
        heading("Use Code Station on your phone")
        paragraph("Check on your sessions and answer them while you're away from your desk.")
            .padding(.bottom, Space.lg + Space.xxs)
        if failed {
            PairingNotice(icon: "wifi.slash",
                          title: noNetwork ? "This Mac isn't on a network" : "Sharing could not start",
                          message: noNetwork ? "Connect it to the same Wi-Fi as your phone, then try again."
                              : failure ?? "",
                          urgent: true)
                .shakes(refusals)
                .padding(.bottom, Space.lg + Space.xxs)
                .arrives(after: Motion.paneStagger * 2, rising: PairingMetrics.paneRise)
        } else if mobileAccess.lastCodeEnded {
            PairingNotice(icon: "clock",
                          title: "The last code ended",
                          message: "No phone used it in time. Show a new one when you're ready.",
                          urgent: false)
                .padding(.bottom, Space.lg + Space.xxs)
                .arrives(after: Motion.paneStagger * 2, rising: PairingMetrics.paneRise)
        }
        VStack(alignment: .leading, spacing: Space.lg) {
            ReachRow(icon: "eye", title: "It can read everything",
                     detail: "Every session in every project on this Mac, not only the one that's open.")
                .arrives(after: Motion.paneStagger * 2, rising: PairingMetrics.paneRise)
            ReachRow(icon: "bolt", title: "It can act for you",
                     detail: "Start sessions, send prompts, stop a turn and answer requests.")
                .arrives(after: Motion.paneStagger * 3, rising: PairingMetrics.paneRise)
            if !failed && !mobileAccess.lastCodeEnded {
                ReachRow(icon: "wifi", title: "Only on this Wi-Fi",
                         detail: "The phone must be on the same network as this Mac. Scan the code only with a phone you trust.")
                    .arrives(after: Motion.paneStagger * 4, rising: PairingMetrics.paneRise)
            }
        }
    }

    @ViewBuilder
    private func codePane(takeover: Bool) -> some View {
        heading(takeover ? "Scan with the other phone" : "Scan the code with your phone")
        VStack(alignment: .leading, spacing: Space.md) {
            StepRow(number: 1) { Text("Open the camera on your phone.") }
                .arrives(after: Motion.paneStagger, rising: PairingMetrics.paneRise)
            StepRow(number: 2) { Text("Point it at the code.") }
                .arrives(after: Motion.paneStagger * 2, rising: PairingMetrics.paneRise)
            StepRow(number: 3) {
                HStack(spacing: Space.xs) {
                    Text("Tap the link. It starts with")
                    Text(share?.url.host() ?? "")
                        .font(Typography.code.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, Space.xs + 1)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: Radius.tag).fill(Theme.field))
                }
            }
            .arrives(after: Motion.paneStagger * 3, rising: PairingMetrics.paneRise)
        }
        .padding(.bottom, Space.lg + Space.xxs)
        Group {
            if takeover {
                PairingStatus(text: "Your phone is still connected", live: true)
            } else {
                PairingStatus(text: "Waiting for your phone", expiresAt: mobileAccess.expiresAt, suffix: "left")
            }
        }
        .arrives(after: Motion.paneStagger * 4, rising: PairingMetrics.paneRise)
        if takeover {
            paragraph("One code works for one phone. A new scan moves everything to that phone.", row: 5)
                .padding(.top, Space.md + Space.xxs)
        } else {
            Spacer(minLength: Space.lg + Space.xxs)
            lifetimeSetting
                .arrives(after: Motion.paneStagger * 5, rising: PairingMetrics.paneRise)
        }
    }

    @ViewBuilder
    private var livePane: some View {
        heading("Your phone is connected")
        ReadingCard(reading: reading)
            .padding(.bottom, Space.lg)
            .arrives(after: Motion.paneStagger, rising: PairingMetrics.paneRise)
        VStack(alignment: .leading, spacing: Space.sm) {
            if let since = share?.connectedAt {
                FactRow(icon: "clock",
                        text: "Connected at \(since.formatted(date: .omitted, time: .shortened)).")
            }
            FactRow(icon: "eye.slash", text: "The code is hidden while a phone is using it.")
            FactRow(icon: "lock",
                    text: "If you lock the phone, it reconnects on its own\(lifetime.reconnectWindow.map { " \($0)" } ?? "").")
        }
        .arrives(after: Motion.paneStagger * 2, rising: PairingMetrics.paneRise)
        Spacer(minLength: Space.lg)
        InlineLink(title: "Show the code for another phone", size: Typography.Size.body, icon: "qrcode") {
            showingAgain = true
        }
        .frame(height: ControlHeight.md)
        .arrives(after: Motion.paneStagger * 3, rising: PairingMetrics.paneRise)
    }

    @ViewBuilder
    private var awayPane: some View {
        heading("Your phone isn't connected right now")
        paragraph("It reconnects on its own when you unlock it. You don't need to scan again.")
            .padding(.bottom, Space.lg + Space.xxs)
        Group {
            if mobileAccess.expiresAt != nil {
                PairingStatus(text: "The code ends in", expiresAt: mobileAccess.expiresAt)
            } else {
                PairingStatus(text: "The code has no time limit")
            }
        }
        .arrives(after: Motion.paneStagger * 2, rising: PairingMetrics.paneRise)
        Spacer(minLength: Space.lg + Space.xxs)
        lifetimeSetting
            .arrives(after: Motion.paneStagger * 3, rising: PairingMetrics.paneRise)
    }

    // The same setting as in Settings, so the time can be changed while the code is out.
    private var lifetimeSetting: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack {
                Text("Keep the code for")
                    .font(Typography.body.weight(.semibold))
                Spacer(minLength: Space.md)
                OptionMenu(value: lifetime.title, matchWidth: false, height: ControlHeight.md, edge: .top,
                           options: MobilePairingLifetime.choices.map { choice in
                               (label: choice.title, checked: choice == lifetime,
                                choose: { settings.mobilePairingLifetime = choice })
                           })
                    .fixedSize()
                    .accessibilityLabel("Keep the code for")
            }
            Text("The time only runs while no phone is connected. A connected phone is never cut off.")
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .lineSpacing(PairingMetrics.detailLine - Typography.Size.detail - 3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // What the phone is reading, so the person at the Mac can see the phone is in use.
    private var reading: ReadingCard.Reading? {
        guard let id = mobileAccess.openSession, let session = store.session(id) else { return nil }
        return .init(id: id, title: session.title, project: store.project(session.projectID)?.name ?? "")
    }

    // MARK: - The foot

    @ViewBuilder
    private func footer(_ phase: PairingPhase) -> some View {
        HStack(spacing: Space.md) {
            switch phase {
            case .off, .failed:
                Spacer(minLength: 0)
                copiedNote
                ActionButton(title: "Not now", tone: .outlined, height: ControlHeight.xl, size: Typography.Size.body,
                             keyboardShortcut: .cancelAction) { dialogs.dismiss() }
                ActionButton(title: phase == .failed ? "Try again" : "Show the code", tone: .green,
                             height: ControlHeight.xl, size: Typography.Size.body, icon: "qrcode",
                             keyboardShortcut: .defaultAction, action: showCode)
                    .disabled(starting)
            case .code(let takeover):
                stopSharing
                Spacer(minLength: 0)
                copiedNote
                if takeover {
                    ActionButton(title: "Keep this phone", tone: .outlined, height: ControlHeight.xl,
                                 size: Typography.Size.body) { showingAgain = false }
                }
                done
            case .live:
                stopSharing
                Spacer(minLength: 0)
                done
            case .away:
                stopSharing
                Spacer(minLength: 0)
                ActionButton(title: "Show the code", tone: .outlined, height: ControlHeight.xl,
                             size: Typography.Size.body, icon: "qrcode") { showingAgain = true }
                done
            }
        }
    }

    private var stopSharing: some View {
        ActionButton(title: "Stop sharing", tone: .dangerOutlined, height: ControlHeight.xl,
                     size: Typography.Size.body) {
            showingAgain = false
            mobileAccess.revoke()
        }
    }

    private var done: some View {
        ActionButton(title: "Done", tone: .green, height: ControlHeight.xl, size: Typography.Size.body,
                     keyboardShortcut: .defaultAction) { dialogs.dismiss() }
    }

    @ViewBuilder
    private var copiedNote: some View {
        if linkCopied {
            Label("Link copied", systemImage: "checkmark")
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .labelStyle(TintedIconLabel(tint: Theme.addition))
                .transition(.fadeIn)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    private func noteCopied() {
        withAnimation(reduceMotion ? nil : Motion.reveal) { linkCopied = true }
        AccessibilityNotification.Announcement("Link copied").post()
        copyNote?.cancel()
        copyNote = Task {
            try? await Task.sleep(for: CopyButton.confirmation)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : Motion.leave) { linkCopied = false }
        }
    }

    // MARK: - Starting

    private func showCode() {
        if share != nil {
            showingAgain = true
            return
        }
        guard !starting else { return }
        let retrying = noNetwork
        starting = true
        Task { @MainActor in
            defer { starting = false }
            do {
                _ = try await mobileAccess.startSharing()
                noNetwork = false
                failure = nil
            } catch let error as LANServerFailure {
                noNetwork = error == .noNetwork
                failure = noNetwork ? nil : error.message
                AccessibilityNotification.Announcement(noNetwork ? "This Mac isn't on a network" : error.message).post()
                if retrying && noNetwork && !reduceMotion {
                    withAnimation(Motion.shake) { refusals += 1 }
                }
            } catch {
                noNetwork = false
                failure = error.localizedDescription
            }
        }
    }
}

// MARK: - Parts

// A label whose icon wears its own colour and whose words keep theirs.
private struct TintedIconLabel: LabelStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Space.sm) {
            configuration.icon.foregroundStyle(tint)
            configuration.title
        }
    }
}

// One thing the phone will be able to do, said before any code exists.
private struct ReachRow: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: Space.lg - 1) {
            Image(systemName: icon)
                .font(.system(size: Typography.Size.body, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: PairingMetrics.rowTile, height: PairingMetrics.rowTile)
                .background(RoundedRectangle(cornerRadius: Radius.control).fill(Theme.field))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(Typography.body.weight(.semibold))
                Text(detail)
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .lineSpacing(PairingMetrics.detailLine - Typography.Size.detail - 3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct StepRow<Content: View>: View {
    let number: Int
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.md + Space.xxs) {
            Text("\(number)")
                .font(Typography.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: PairingMetrics.stepMark, height: PairingMetrics.stepMark)
                .background(Circle().fill(Theme.field))
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                .accessibilityHidden(true)
            content
                .font(Typography.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Step \(number)"))
    }
}

// The amber bar that says the code is waiting and how long it has left, or the green one
// for a phone that is still on while a second one scans.
private struct PairingStatus: View {
    let text: String
    var live = false
    var expiresAt: Date? = nil
    var suffix: String? = nil

    var body: some View {
        HStack(spacing: Space.md + 1) {
            Breathing(active: !live, period: Breath.slowPeriod, depth: Breath.deep) {
                Circle()
                    .fill(live ? Theme.addition : Theme.attention)
                    .frame(width: PairingMetrics.statusDot, height: PairingMetrics.statusDot)
            }
            Text(text)
            Spacer(minLength: Space.md)
            if let expiresAt {
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    TickingReading(since: expiresAt, reading: PairingClock.reading(until: expiresAt)) { clock in
                        Text(clock)
                            .font(Typography.body.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(Theme.attentionText)
                    }
                    if let suffix {
                        Text(suffix)
                            .font(Typography.detail)
                            .opacity(0.85)
                    }
                }
            }
        }
        .font(Typography.body.weight(.semibold))
        .foregroundStyle(live ? Theme.addition : Theme.attentionText)
        .padding(.horizontal, Space.lg)
        .frame(height: PairingMetrics.statusHeight)
        .background(RoundedRectangle(cornerRadius: Radius.control)
            .fill(live ? Theme.addition.opacity(0.11) : Theme.attentionWash))
        .accessibilityElement(children: .combine)
    }
}

// What the phone is looking at right now: a session, with its project's tile, or the list.
private struct ReadingCard: View {
    struct Reading: Equatable {
        let id: UUID
        let title: String
        let project: String
    }

    let reading: Reading?

    var body: some View {
        HStack(spacing: Space.lg - 1) {
            Group {
                if let reading {
                    ProjectTileView(name: reading.project, tint: Theme.projectTint(for: reading.project),
                                    side: PairingMetrics.readingTile)
                } else {
                    Image(systemName: "list.bullet")
                        .font(.system(size: Typography.Size.body, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: PairingMetrics.readingTile, height: PairingMetrics.readingTile)
                        .background(RoundedRectangle(cornerRadius: Radius.control).fill(Theme.field))
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(reading.map { "Reading now, in \($0.project)" } ?? "Looking at")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                Text(reading?.title ?? "The list of sessions")
                    .font(Typography.body.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .id(reading?.id)
            .arrives(after: 0, rising: PairingMetrics.paneRise)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.lg - 1)
        .frame(minHeight: PairingMetrics.readingHeight)
        .background(RoundedRectangle(cornerRadius: Radius.card).fill(Theme.sunken))
        .accessibilityElement(children: .combine)
    }
}

private struct FactRow: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
            Image(systemName: icon)
                .font(.system(size: Typography.Size.detail))
                .foregroundStyle(.tertiary)
                .frame(width: Space.xl)
                .accessibilityHidden(true)
            Text(text)
                .lineSpacing(PairingMetrics.detailLine - Typography.Size.detail - 3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(Typography.detail)
        .foregroundStyle(.secondary)
    }
}

// A box in the right column for something the person should know before they go on: the
// Mac being on no network, or the last code having run out.
private struct PairingNotice: View {
    let icon: String
    let title: String
    let message: String
    let urgent: Bool

    var body: some View {
        HStack(alignment: .top, spacing: Space.md + 1) {
            Image(systemName: icon)
                .font(.system(size: Typography.Size.body, weight: .medium))
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(Typography.body.weight(.semibold))
                Text(message)
                    .font(Typography.detail)
                    .lineSpacing(PairingMetrics.detailLine - Typography.Size.detail - 3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.warningText)
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.lg - 1)
        .background(RoundedRectangle(cornerRadius: Radius.control).fill(Theme.warningBackground))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(urgent ? .isStaticText : .updatesFrequently)
    }
}

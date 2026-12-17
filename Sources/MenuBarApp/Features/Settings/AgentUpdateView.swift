import SwiftUI
import StationCore

// Says whether the agent's CLI is behind its release. It never runs the update: the CLI
// belongs to whatever installed it, so the card names the command and leaves it to the person.
struct AgentUpdateView: View {
    let update: AgentUpdate
    var installedVersion: String?
    var readingVersion = false
    let check: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsDetails = false

    private var busy: Bool { update.isChecking || readingVersion }
    private var tint: Color {
        if update.phase == .failed || update.isUnsupported { return Theme.warningText }
        return update.isOutOfDate ? Theme.attentionText : Theme.accent
    }
    private var title: String {
        switch update.phase {
        case .checking: "Checking for a newer release"
        case .failed: "Update check needs a look"
        case .idle:
            update.isOutOfDate ? "\(update.agent.title) is out of date" : "\(update.agent.title) version"
        }
    }
    private var detail: String {
        if let problem = update.problem { return problem }
        if update.isUnsupported {
            return "Code Station needs \(update.agent.title) \(update.agent.minimumVersion) or newer. Update it before starting another session."
        }
        if update.isOutOfDate {
            guard let method = update.plan?.method else {
                return "A newer release is out. Update it through the app or package manager that installed it."
            }
            return "A newer release is out. Update it with \(method), then check again. Reopen existing sessions to use the new CLI."
        }
        if update.plan == nil, update.path != nil {
            return "This copy is updated by the app or package manager that installed it."
        }
        if update.latestVersion != nil { return "Your installed CLI is current with this release channel." }
        return "The version of the command Code Station uses for your sessions."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            HStack(alignment: .top, spacing: Space.lg) {
                IconBadge(icon: update.isOutOfDate ? "exclamationmark.circle" : "arrow.down.circle",
                          tint: tint, side: ControlHeight.lg)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                VStack(alignment: .leading, spacing: Space.sm) {
                    Text(title)
                        .font(Typography.body.weight(.semibold))
                        .contentTransition(.opacity)
                    Text(detail)
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if update.isUnsupported {
                    ReasonBadge(text: "Update needed", tone: .failed)
                } else if update.isOutOfDate {
                    ReasonBadge(text: "Out of date", tone: .choice)
                }
            }

            // The versions and the command sit behind the fold, since the title and the
            // badge already say whether the CLI is behind. Checking again stays in reach.
            HStack(alignment: .center, spacing: Space.md) {
                DisclosureHeader(isExpanded: $showsDetails, show: "Show update details", hide: "Hide update details") {
                    Text("Update details").font(Typography.caption).foregroundStyle(.secondary)
                    if let method = update.plan?.method {
                        Text("· \(method)").font(Typography.caption).foregroundStyle(.tertiary)
                    }
                }
                Spacer(minLength: Space.lg)
                actions
            }
            if showsDetails {
                details.transition(.fold)
            }
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .motion(Motion.reveal, value: showsDetails)
        .motion(Motion.control, value: update.announcements)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(update.agent.title) updates")
        .onChange(of: update.announcements) {
            AccessibilityNotification.Announcement(title).post()
        }
    }

    private var versions: some View {
        VersionComparison(installed: update.installedVersion ?? installedVersion ?? (readingVersion ? "Reading…" : "Unknown"),
                          available: update.hasUpdate ? update.latestVersion : nil)
    }

    private var actions: some View {
        HStack(spacing: Space.md) {
            if busy {
                LoopSpinner(colour: tint, size: Typography.Size.detail)
                Text("Checking…")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
            } else if update.latestVersion != nil, !update.isOutOfDate, update.problem == nil {
                Label("Up to date", systemImage: "checkmark.circle.fill")
                    .font(Typography.caption)
                    .foregroundStyle(Theme.accent)
            }
            GlyphButton(icon: "arrow.clockwise", side: ControlHeight.lg, action: check)
                .disabled(busy)
                .appTooltip("Check for updates")
                .accessibilityLabel("Check for \(update.agent.title) updates")
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            versions.padding(.bottom, Space.sm)
            if let path = update.path {
                Text("Executable").capsText().foregroundStyle(.secondary)
                Text(path).font(Typography.data).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let plan = update.plan {
                Text("Update command").capsText().foregroundStyle(.secondary)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.lg) {
                        command(plan.command)
                        Spacer(minLength: 0)
                        copyCommand(plan.command)
                    }
                    VStack(alignment: .leading, spacing: Space.md) {
                        command(plan.command)
                        copyCommand(plan.command)
                    }
                }
            }
            if let checkedAt = update.checkedAt {
                Text("Release checked \(checkedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(Typography.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.lg)
        .background(Theme.sunken, in: RoundedRectangle(cornerRadius: Radius.inset))
    }

    private func command(_ command: String) -> some View {
        Text(command).font(Typography.code).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func copyCommand(_ command: String) -> some View {
        if update.isOutOfDate {
            CopyButton("Copy update command", size: Typography.Size.detail) { command }
                .transition(.fadeIn)
        }
    }
}

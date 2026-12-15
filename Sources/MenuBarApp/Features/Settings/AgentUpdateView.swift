import SwiftUI

struct AgentUpdateView: View {
    let update: AgentUpdate
    var installedVersion: String?
    var readingVersion = false
    var anotherUpdateRunning = false
    let check: () -> Void
    let install: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsDetails = false

    private var busy: Bool { update.isWorking || update.isChecking || readingVersion }
    private var offersUpdate: Bool { update.hasUpdate || update.isUnsupported }
    private var tint: Color {
        if update.phase == .failed || update.isUnsupported { return Theme.warningText }
        return offersUpdate ? Theme.attentionText : Theme.accent
    }
    private var title: String {
        switch update.phase {
        case .updating: "Updating \(update.agent.title)"
        case .verifying: "Checking the installed version"
        case .updated: "\(update.agent.title) is updated"
        case .failed: "Update needs a look"
        case .checking: "Checking for a newer release"
        case .idle:
            offersUpdate ? "A newer \(update.agent.title) is ready" : "\(update.agent.title) version"
        }
    }
    private var detail: String {
        if let problem = update.problem { return problem }
        if update.isWorking {
            return "Using \(update.plan?.method ?? "the installed updater"). Models refresh when the update finishes."
        }
        if update.isUnsupported {
            return "Code Station needs \(update.agent.title) \(update.agent.minimumVersion) or newer. Update before starting another session."
        }
        if update.phase == .updated { return "The installed version is verified. Reopen existing sessions to use the new CLI." }
        if update.plan == nil, update.path != nil {
            return "Update this copy through the app or package manager that installed it, then check again."
        }
        if offersUpdate { return "Updates bring model support, features and fixes to the CLI Code Station uses." }
        if update.latestVersion != nil { return "Your installed CLI is current with this release channel." }
        return "The version of the command Code Station uses for your sessions."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            HStack(alignment: .top, spacing: Space.lg) {
                IconBadge(icon: update.phase == .updated ? "checkmark" : "arrow.down.circle",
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
                } else if offersUpdate, !update.isWorking {
                    ReasonBadge(text: "Update available", tone: .choice)
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: Space.xl) {
                    versions
                    Spacer(minLength: Space.lg)
                    actions
                }
                VStack(alignment: .leading, spacing: Space.lg) {
                    versions
                    actions
                }
            }

            DisclosureHeader(isExpanded: $showsDetails, show: "Show update details", hide: "Hide update details") {
                Text("Update details").font(Typography.caption).foregroundStyle(.secondary)
                if let method = update.plan?.method {
                    Text("· \(method)").font(Typography.caption).foregroundStyle(.tertiary)
                }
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
            if !update.isWorking { AccessibilityNotification.Announcement(title).post() }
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
                Text(update.isWorking ? "\(update.phase == .verifying ? "Verifying" : "Updating")…" : "Checking…")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
            } else if update.latestVersion != nil, !offersUpdate, update.problem == nil {
                Label("Up to date", systemImage: "checkmark.circle.fill")
                    .font(Typography.caption)
                    .foregroundStyle(Theme.accent)
            }
            GlyphButton(icon: "arrow.clockwise", side: ControlHeight.lg, action: check)
                .disabled(busy || anotherUpdateRunning)
                .appTooltip("Check for updates")
                .accessibilityLabel("Check for \(update.agent.title) updates")
            if offersUpdate || update.isWorking {
                ActionButton(title: "Update \(update.agent.title)", tone: .green, icon: "arrow.down.circle", action: install)
                    .disabled(!update.canUpdate || anotherUpdateRunning)
                    .appTooltip(anotherUpdateRunning ? "Wait for the other agent's update to finish." : nil)
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            if let path = update.path {
                Text("Executable").capsText().foregroundStyle(.secondary)
                Text(path).font(Typography.data).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let plan = update.plan {
                Text("Update command").capsText().foregroundStyle(.secondary)
                Text(plan.command).font(Typography.code).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let checkedAt = update.checkedAt {
                Text("Release checked \(checkedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(Typography.caption).foregroundStyle(.secondary)
            }
            if !update.output.isEmpty {
                Hairline()
                ScrollView {
                    Text(update.output).font(Typography.data).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollCap(ScrollCap.short)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.lg)
        .background(Theme.sunken, in: RoundedRectangle(cornerRadius: Radius.inset))
    }
}

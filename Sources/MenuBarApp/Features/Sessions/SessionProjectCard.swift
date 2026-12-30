import SwiftUI
import StationCore

// The accent line down the leading edge of the project that leads the session.
private let leadRailWidth: CGFloat = 3

struct SessionProjectCard: View {
    let project: Project
    var lead: Bool? = nil
    let usesWorktree: Bool
    let report: GitFreshness.Report?
    @Binding var startPoint: SessionStartPoint
    @Binding var carryChanges: Bool
    @Binding var updateDefaultBranch: Bool
    let selectWorktree: () -> Void
    let selectProjectFolder: () -> Void
    let onChoose: () -> Void
    // A fetch the user asked to run again, while it runs.
    let retry: FreshnessRetries.Attempt?
    // The retry just got through to origin.
    let reachedOrigin: Bool
    let retryFetch: () -> Void
    let stopFetch: () -> Void
    var detach: (() -> Void)? = nil
    // Off where the project is already named beside the card, so it is not said twice.
    var showsName = true
    // What the card is still waiting to hear about this project, while it waits.
    var waiting: String? = nil
    // Changes each time a link jumps to this card, which rings it once.
    var ring: Int? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var concern: SessionProjectConcern? { SessionProjectConcern(report) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SessionProjectLine(project: project, lead: lead, usesWorktree: usesWorktree,
                               selectWorktree: selectWorktree,
                               selectProjectFolder: selectProjectFolder, detach: detach,
                               showsName: showsName, nameFont: Typography.title) {
                // The fetched line already says the trouble is over.
                if let concern, !reachedOrigin {
                    ReasonBadge(text: concern.reason, tone: concern.tone)
                        .transition(.opacity)
                }
            }
            .frame(minHeight: Theme.subHeaderHeight)
            if reachedOrigin, let report {
                ReachedOriginRow(report: report)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .fadeIn, removal: .fold))
            }
            if let waiting {
                VStack(spacing: 0) {
                    Hairline()
                    HStack(spacing: Space.md) {
                        LoopSpinner()
                        Text(waiting)
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Space.xl)
                    .padding(.vertical, Space.lg)
                }
                .accessibilityElement(children: .combine)
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .fadeIn, removal: .fold))
            }
            if let report, let concern {
                VStack(spacing: 0) {
                    Hairline(concern.tone.edge)
                    FreshnessNotice(report: report, forWorktree: usesWorktree,
                                    projectPath: project.path, startPoint: $startPoint,
                                    carryChanges: $carryChanges,
                                    updateDefaultBranch: $updateDefaultBranch, onChoose: onChoose,
                                    retry: retry, retryFetch: retryFetch, stopFetch: stopFetch)
                }
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .fadeIn, removal: .fold))
            }
        }
        .smoothlyResizes(when: concern)
        .smoothlyResizes(when: reachedOrigin)
        .smoothlyResizes(when: waiting)
        .background(Theme.card)
        .overlay(alignment: .leading) {
            if lead == true { Rectangle().fill(Theme.accent).frame(width: leadRailWidth) }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.floating))
        .overlay(RoundedRectangle(cornerRadius: Radius.floating).stroke(Theme.border))
        .jumpRing(ring, cornerRadius: Radius.floating)
    }
}

// Projects with nothing to look at, one line each inside one card, so a long workspace
// keeps its room for the projects that do need a look.
struct SessionReadyList<Row: View>: View {
    let ids: [UUID]
    @ViewBuilder let row: (UUID) -> Row

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            ForEach(ids, id: \.self) { id in
                VStack(spacing: 0) {
                    if id != ids.first { Hairline() }
                    row(id)
                }
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .fadeIn, removal: .fold))
            }
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Radius.floating))
        .overlay(RoundedRectangle(cornerRadius: Radius.floating).stroke(Theme.border))
    }
}

// One ready project folded to a line: what it is, the state its check found, and the two
// things that can still be changed about it.
struct SessionReadyRow: View {
    let project: Project
    let lead: Bool
    let usesWorktree: Bool
    let report: GitFreshness.Report?
    // The check against origin has not come back yet.
    let checking: Bool
    let selectWorktree: () -> Void
    let selectProjectFolder: () -> Void
    var detach: (() -> Void)? = nil

    private var state: (text: String, ok: Bool) {
        guard project.isGitRepository else { return ("Not a Git repository", false) }
        guard let report else { return ("Not checked", false) }
        if let remote = report.remoteRef, report.fetched { return ("Up to date with \(remote)", true) }
        if let branch = report.currentBranch { return ("On \(branch)", true) }
        return ("Ready", true)
    }

    var body: some View {
        SessionProjectLine(project: project, lead: lead, usesWorktree: usesWorktree,
                           selectWorktree: selectWorktree,
                           selectProjectFolder: selectProjectFolder, detach: detach,
                           nameFont: Typography.body.weight(.semibold)) {
            HStack(spacing: Space.xs) {
                if checking {
                    LoopSpinner()
                    Text("Checking origin")
                } else {
                    if state.ok {
                        Image(systemName: "checkmark")
                            .font(Typography.micro)
                            .foregroundStyle(Theme.addition)
                            .accessibilityHidden(true)
                    }
                    Text(state.text)
                }
            }
            .font(Typography.caption)
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .contentTransition(.opacity)
            .motion(Motion.control, value: checking)
            .accessibilityElement(children: .combine)
        }
        .padding(.vertical, Space.sm)
        .hoverFill(cornerRadius: 0)
        .overlay(alignment: .leading) {
            if lead { Rectangle().fill(Theme.accent).frame(width: leadRailWidth) }
        }
    }
}

// The line every project in a new session leads with, as a card's header or as a whole
// row: its dot and name, what is known about it, then how it is checked out and the way
// to take it off the session.
private struct SessionProjectLine<Facts: View>: View {
    let project: Project
    let lead: Bool?
    let usesWorktree: Bool
    let selectWorktree: () -> Void
    let selectProjectFolder: () -> Void
    let detach: (() -> Void)?
    var showsName = true
    let nameFont: Font
    @ViewBuilder let facts: Facts

    var body: some View {
        HStack(spacing: Space.md) {
            if showsName {
                ProjectDot(tint: Theme.projectTint(for: project.name), size: 10)
                Text(project.name)
                    .font(nameFont)
                    .lineLimit(1)
                    .truncationMode(.middle)
                // Every other project in the session is attached, so only the lead is marked.
                if lead == true {
                    MonoChip(text: project.kind == .folder ? "Lead folder" : "Lead project",
                             size: Typography.Size.micro, tint: Theme.accent)
                }
                facts
                Spacer(minLength: Space.md)
            }
            CheckoutModePicker(usesWorktree: usesWorktree,
                               supportsWorktree: project.isGitRepository,
                               selectWorktree: selectWorktree,
                               selectProjectFolder: selectProjectFolder)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Checkout mode for \(project.name)")
            // With no name to lead the line, the pills lead it and the facts follow.
            if !showsName {
                facts
                Spacer(minLength: 0)
            }
            if let detach {
                Button(action: detach) {
                    Image(systemName: "xmark")
                        .font(Typography.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: ControlHeight.md, height: ControlHeight.md)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverFill()
                .accessibilityLabel("Detach \(project.name) from this session")
                .appTooltip("Detach from this session")
            } else if lead != nil {
                // The lead cannot come off, and its pills still line up with the rest.
                Color.clear.frame(width: ControlHeight.md, height: ControlHeight.md)
            }
        }
        .padding(.leading, Space.xl)
        .padding(.trailing, Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SessionCheckoutPath {
    let name: String
    let branch: String?
    let path: String
}

struct SessionCheckoutPaths<BranchField: View>: View {
    let entries: [SessionCheckoutPath]
    @ViewBuilder let branchField: BranchField
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DisclosureHeader(isExpanded: $expanded, show: "Show branch and checkout paths",
                             hide: "Hide branch and checkout paths") {
                Text("Branch and checkout paths").font(Typography.detail)
            }
            .foregroundStyle(.secondary)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            // Keep the field mounted so closing the section does not cancel branch validation.
            VStack(alignment: .leading, spacing: Space.md) {
                branchField
                VStack(alignment: .leading, spacing: Space.md) {
                    ForEach(entries.indices, id: \.self) { index in
                        let entry = entries[index]
                        VStack(alignment: .leading, spacing: Space.xs) {
                            if let branch = entry.branch {
                                Text("\(entry.name): \(branch)")
                            }
                            Text(entry.path)
                        }
                        .font(Typography.code)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .foregroundStyle(.secondary)
            }
            .padding(.top, Space.md)
            .frame(height: expanded ? nil : 0, alignment: .top)
            .opacity(expanded ? 1 : 0)
            .clipped()
            .disabled(!expanded)
            .allowsHitTesting(expanded)
            .accessibilityHidden(!expanded)
        }
        .smoothlyResizes(when: expanded)
    }
}

// The heading of both new-session sheets, which is also where the session gets its name.
struct NewSessionTitle<Trailing: View>: View {
    @Binding var title: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: Space.md) {
            TitleMark(icon: "plus.bubble")
                .padding(.trailing, Space.xs)
            TypedTitle(heading: "New session", prompt: "Name this session",
                       note: "Or let your first prompt name it", text: $title)
            Spacer(minLength: Space.md)
            trailing
        }
    }
}

// `accepted` stays false until every project has checked the typed name.
struct SessionBranchField: View {
    private static let typingPause: Duration = .milliseconds(250)

    let placeholder: String
    @Binding var name: String
    let projects: [Project]
    @Binding var accepted: Bool

    @State private var problem: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        LabeledField("Branch") {
            TextField(placeholder, text: $name).appTextField()
            if let problem {
                Text(problem)
                    .font(Typography.detail)
                    .foregroundStyle(Theme.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .fadeIn, removal: .fold))
            }
        }
        .motion(Motion.reveal, value: problem)
        .task(id: [name.trimmed] + projects.map(\.path)) { await check(name.trimmed) }
    }

    private func check(_ branch: String) async {
        accepted = false
        guard !branch.isEmpty else {
            problem = nil
            accepted = true
            return
        }
        guard (try? await Task.sleep(for: Self.typingPause)) != nil else { return }
        var found: String?
        for project in projects {
            if let message = await GitBranches.nameProblem(branch, at: project.path) {
                found = projects.count > 1 ? "\(project.name): \(message)" : message
                break
            }
        }
        guard !Task.isCancelled else { return }
        problem = found
        accepted = found == nil
    }
}

struct SessionCreationImpact {
    let updates: Int
    let worktrees: Int

    var text: String {
        let folders = updates == 0
            ? "Project folders will stay unchanged during creation."
            : "Will update \(updates) project folder\(updates == 1 ? "" : "s")."
        guard worktrees > 0 else { return folders }
        return "\(folders) \(worktrees) worktree\(worktrees == 1 ? " will" : "s will") be created."
    }
}

// A retried fetch got through. Shown for a moment, so the notice that goes with it is
// seen to leave for a reason rather than simply vanish.
private struct ReachedOriginRow: View {
    let report: GitFreshness.Report

    private var text: String {
        guard !report.isStale, let branch = report.defaultBranch else { return "Fetched \(report.remote)." }
        return "Fetched \(report.remote). \(branch) is at its latest revision."
    }

    var body: some View {
        HStack(spacing: Space.md) {
            Image(systemName: "checkmark.circle.fill")
                .font(Typography.body)
            Text(text)
                .font(Typography.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Theme.addition)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.lg)
        .background(Theme.addition.opacity(0.08))
        .accessibilityElement(children: .combine)
        .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}

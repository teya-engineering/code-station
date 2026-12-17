import SwiftUI
import StationCore

// A person as a small tile: their initials on their own colour, the same one wherever
// their name shows up. It stands beside the written name, so it never rests on colour.
struct AuthorTile: View {
    let name: String
    var side: CGFloat = BlameMetrics.tile

    static func initials(of name: String) -> String {
        let words = name.replacing("[bot]", with: "").split { !$0.isLetter && !$0.isNumber }
        guard let first = words.first else { return "?" }
        if words.count == 1 { return String(first.prefix(2)) }
        return String(first.prefix(1) + (words.last?.prefix(1) ?? "")).uppercased()
    }

    var body: some View {
        let tint = Theme.projectTint(for: name)
        Text(Self.initials(of: name))
            .font(.system(size: side * 0.4, weight: .semibold))
            .foregroundStyle(tint.ink)
            .frame(width: side, height: side)
            .background(tint.fill, in: RoundedRectangle(cornerRadius: side * 0.27))
            .accessibilityHidden(true)
    }
}

// How long ago something happened, in the few words a column or a chip has room for.
enum CommitAge {
    static func days(since date: Date, now: Date = Date()) -> Int {
        max(0, Int(now.timeIntervalSince(date) / 86_400))
    }

    static func words(since date: Date, now: Date = Date()) -> String {
        let days = days(since: date, now: now)
        return switch days {
        case 0: "today"
        case ..<14: "\(counted(days, "day")) ago"
        case ..<60: "\(counted(Int((Double(days) / 7).rounded()), "week")) ago"
        case ..<365: "\(counted(Int((Double(days) / 30.4).rounded()), "month")) ago"
        default: "\(counted(days / 365, "year")) ago"
        }
    }

    static func short(since date: Date, now: Date = Date()) -> String {
        let days = days(since: date, now: now)
        return switch days {
        case ..<14: "\(days)d"
        case ..<60: "\(Int((Double(days) / 7).rounded()))w"
        case ..<365: "\(Int((Double(days) / 30.4).rounded()))mo"
        default: "\(days / 365)y"
        }
    }

    // The day as the blame column writes it: "11 Dec 2026".
    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.day(.twoDigits).month(.abbreviated).year())
    }
}

// One commit, said the same way wherever it is pointed at: who, when, what and why, the
// hash, the pull request, how much it changed, and where in the open file it wrote. It
// is the content of a hanging `Tooltip` that takes clicks.
struct CommitCard: View {
    struct Commit: Equatable {
        var author: String
        var date: Date
        var subject: String
        var body = ""
        var hash: String
        var pullRequest: Int?
        var added = 0
        var removed = 0
        var files = 0
    }

    enum Subject: Equatable {
        case commit(Commit)
        // Lines that differ from the last commit.
        case uncommitted
        // A file git has never been given.
        case newFile
    }

    // Where the commit wrote in the open file, as stretches of lines counted from zero.
    struct Places: Equatable {
        var lineCount: Int
        var runs: [Range<Int>]
        // The line the card was opened from.
        var here: Int?
    }

    enum Scope: Equatable {
        case file(Places)
        // The last change to a file or a folder, named.
        case lastChange(String)
    }

    let subject: Subject
    var scope: Scope?
    var openRemote: (() -> Void)?
    var ask: (() -> Void)?
    var jump: ((Int) -> Void)?
    var openChanges: (() -> Void)?

    @State private var drawn = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            switch subject {
            case .commit(let commit): committed(commit)
            case .uncommitted:
                unsaved(icon: "pencil", tint: Theme.attention, ink: Theme.attentionText,
                        title: "Not committed yet", detail: "Changed in this worktree",
                        text: "This line differs from the last commit. It gets an author and a date when it is committed.")
            case .newFile:
                unsaved(icon: "doc", tint: Theme.addition, ink: Theme.addition,
                        title: "New file", detail: "Git is not tracking it yet",
                        text: "Blame starts with the first commit that holds this file. Until then every line is yours.")
            }
        }
        .padding(Space.card)
        .frame(width: BlameMetrics.card, alignment: .leading)
        .onAppear { drawn = true }
    }

    @ViewBuilder private func committed(_ commit: Commit) -> some View {
        HStack(spacing: Space.md) {
            AuthorTile(name: commit.author)
            VStack(alignment: .leading, spacing: 0) {
                Text(commit.author).font(Typography.body.weight(.semibold)).lineLimit(1).truncationMode(.tail)
                Text("\(CommitAge.day(commit.date)) at \(commit.date.formatted(date: .omitted, time: .shortened))")
                    .font(Typography.caption).foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: 0)
            Text(CommitAge.words(since: commit.date))
                .font(Typography.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                .padding(.horizontal, Space.sm).padding(.vertical, Space.xs)
                .background(Theme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.inset))
                .fixedSize()
        }
        .accessibilityElement(children: .combine)

        VStack(alignment: .leading, spacing: Space.xs) {
            Text(commit.subject).font(Typography.body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if !commit.body.isEmpty {
                Text(commit.body).font(Typography.detail).foregroundStyle(Theme.secondaryText)
                    .lineLimit(6).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .transition(.fadeIn)
            }
        }
        .motion(Motion.reveal, value: commit.body)

        HStack(spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Text(String(commit.hash.prefix(7))).font(Typography.data)
                CopyButton(text: { commit.hash })
                    .accessibilityLabel("Copy commit hash \(commit.hash.prefix(7))")
            }
            .padding(.leading, Space.sm).padding(.trailing, Space.xs)
            .frame(height: ControlHeight.xs)
            .background(Theme.field, in: RoundedRectangle(cornerRadius: Radius.inset))
            if let number = commit.pullRequest {
                HStack(spacing: Space.xs) {
                    PullRequestMark(symbol: .merge, size: Typography.Size.caption)
                    Text(verbatim: "#\(number)").font(Typography.data.weight(.semibold))
                }
                .foregroundStyle(Theme.mergedText)
                .padding(.horizontal, Space.sm)
                .frame(height: ControlHeight.xs)
                .background(Theme.mergedWash, in: RoundedRectangle(cornerRadius: Radius.inset))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Pull request \(number)")
            }
            Spacer(minLength: 0)
            if commit.files > 0 {
                HStack(spacing: Space.sm) {
                    DiffPair(added: commit.added, removed: commit.removed, spacing: Space.sm)
                    Text(counted(commit.files, "file")).font(Typography.data).foregroundStyle(Theme.secondaryText)
                }
                .transition(.fadeIn)
            }
        }
        .motion(Motion.reveal, value: commit.files)

        if let scope {
            VStack(alignment: .leading, spacing: Space.md) {
                Hairline()
                switch scope {
                case .file(let places):
                    let total = places.runs.reduce(0) { $0 + $1.count }
                    (Text(counted(total, "line")).fontWeight(.semibold).foregroundStyle(.primary)
                     + Text(" of \(places.lineCount) in this file"
                            + (places.runs.count > 1 ? ", in \(places.runs.count) places" : "")))
                        .font(Typography.caption).foregroundStyle(Theme.secondaryText)
                    strip(places).id(commit.hash)
                case .lastChange(let name):
                    (Text("The last change to ") + Text(name).fontWeight(.semibold).foregroundStyle(.primary))
                        .font(Typography.caption).foregroundStyle(Theme.secondaryText).lineLimit(2)
                }
            }
        }

        if openRemote != nil || ask != nil {
            HStack {
                if let openRemote { InlineLink(title: "Open on GitHub", action: openRemote) }
                Spacer(minLength: 0)
                if let ask { InlineAskButton(title: "Ask why this changed", action: ask) }
            }
        }
    }

    // The file from its first line to its last, with a segment for each place the commit
    // wrote. A segment is a button that goes there.
    private func strip(_ places: Places) -> some View {
        GeometryReader { geometry in
            let unit = geometry.size.width / CGFloat(max(places.lineCount, 1))
            ZStack(alignment: .topLeading) {
                ForEach(Array(places.runs.enumerated()), id: \.offset) { index, run in
                    let width = max(BlameMetrics.stripSegment, CGFloat(run.count) * unit)
                    Button { jump?(run.lowerBound) } label: {
                        RoundedRectangle(cornerRadius: Radius.tag / 2).fill(Theme.accent.opacity(0.75))
                            .frame(width: drawn ? width : 0, height: BlameMetrics.strip, alignment: .leading)
                            .frame(width: width, alignment: .leading)
                            .contentShape(Rectangle().inset(by: -Space.sm))
                    }
                    .buttonStyle(.plain)
                    .offset(x: min(CGFloat(run.lowerBound) * unit, geometry.size.width - width))
                    .motion(Motion.draw.delay(Double(min(index, BlameMetrics.turnLimit)) * Motion.stagger), value: drawn)
                    .accessibilityLabel(run.count == 1 ? "Go to line \(run.lowerBound + 1)"
                                        : "Go to lines \(run.lowerBound + 1) to \(run.upperBound)")
                }
                if let here = places.here {
                    Capsule().fill(Color.primary)
                        .frame(width: BlameMetrics.stripMark, height: BlameMetrics.strip + Space.sm)
                        .offset(x: (CGFloat(here) + 0.5) * unit - BlameMetrics.stripMark / 2, y: -Space.sm / 2)
                        .motion(Motion.control, value: here)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(height: BlameMetrics.strip)
        .background(Theme.field, in: RoundedRectangle(cornerRadius: Radius.tag))
    }

    @ViewBuilder private func unsaved(icon: String, tint: Color, ink: Color, title: String, detail: String,
                                      text: String) -> some View {
        HStack(spacing: Space.md) {
            Image(systemName: icon).font(Typography.body.weight(.semibold)).foregroundStyle(ink)
                .frame(width: BlameMetrics.tile, height: BlameMetrics.tile)
                .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: Radius.control))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(Typography.body.weight(.semibold))
                Text(detail).font(Typography.caption).foregroundStyle(Theme.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
        Text(text).font(Typography.detail).foregroundStyle(Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        if let openChanges { InlineLink(title: "Open in Changes", action: openChanges) }
    }
}

import Foundation
import StationCore

// What a brief already names, read off its text as it is typed: the trace ids, a time, the
// projects it mentions, a version and a deployment. Marking them in the text and listing
// them under the editor is what tells the person a pasted id or link was understood before
// the brief is sent. Nothing here changes the brief; the agent still reads the words as
// they were written.
enum TroubleshootRecognised {
    enum Kind: Equatable {
        case trace
        case time
        case projects
        case version
        case environment
    }

    struct Detail: Identifiable, Equatable {
        let kind: Kind
        let label: String
        // Where the words stand in the text, so the editor can mark them in place.
        var ranges: [NSRange] = []

        var id: String { label }

        var icon: String {
            switch kind {
            case .trace: "link"
            case .time: "clock"
            case .projects: "shippingbox"
            case .version: "tag"
            case .environment: "globe"
            }
        }
    }

    static func details(in text: String, projects: [String] = [],
                        environments: [TroubleshootEnvironment] = []) -> [Detail] {
        let whole = text as NSString
        var found: [Detail] = []
        for traceID in TraceInput.traceIDs(in: text) {
            found.append(Detail(kind: .trace, label: "Trace " + shortened(traceID),
                                ranges: ranges(of: traceID, in: whole)))
        }
        if let match = text.firstMatch(of: timePattern), let time = timeWindow(in: text) {
            found.append(Detail(kind: .time, label: time, ranges: [NSRange(match.range, in: text)]))
        }
        let named = projects.filter { !$0.isEmpty && text.localizedCaseInsensitiveContains($0) }
        if !named.isEmpty {
            found.append(Detail(kind: .projects, label: named.joined(separator: ", "),
                                ranges: named.flatMap { ranges(of: $0, in: whole) }))
        }
        if let version = text.firstMatch(of: versionPattern) {
            found.append(Detail(kind: .version, label: "Version \(version.output.1)",
                                ranges: [NSRange(version.output.1.startIndex..<version.output.1.endIndex, in: text)]))
        }
        if let place = environment(in: text, environments: environments) {
            found.append(Detail(kind: .environment, label: place.environment.title, ranges: [place.range]))
        }
        return found
    }

    // Every stretch of the text that was recognised, for the editor to mark.
    static func marks(in text: String, projects: [String] = [],
                      environments: [TroubleshootEnvironment] = []) -> [NSRange] {
        details(in: text, projects: projects, environments: environments).flatMap(\.ranges)
    }

    // The first version written in the text, which the agent is told to compare with the
    // release before it.
    static func version(in text: String) -> String? {
        text.firstMatch(of: versionPattern).map { String($0.output.1) }
    }

    // The first deployment the text names, by the name it goes by, its title, or the
    // usual long and short words for it. The earliest one written wins, since that is
    // where the person said the problem is.
    static func environment(in text: String,
                            environments: [TroubleshootEnvironment]) -> (environment: TroubleshootEnvironment, range: NSRange)? {
        let whole = NSRange(location: 0, length: (text as NSString).length)
        var first: (environment: TroubleshootEnvironment, range: NSRange)?
        for environment in environments {
            for word in words(for: environment) {
                let pattern = #"(?<![\w-])"# + NSRegularExpression.escapedPattern(for: word) + #"(?![\w-])"#
                guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                      let match = regex.firstMatch(in: text, range: whole) else { continue }
                if first.map({ match.range.location < $0.range.location }) ?? true {
                    first = (environment, match.range)
                }
            }
        }
        return first
    }

    // People write "production" for a deployment the site calls "prd". Each family of
    // words stands for the deployment whose own name or title is one of them.
    private static let families = [["production", "prod", "prd"], ["staging", "stg"], ["development", "dev"]]

    private static func words(for environment: TroubleshootEnvironment) -> Set<String> {
        var words: Set<String> = [environment.name.lowercased(), environment.title.lowercased()]
        for family in families where !words.isDisjoint(with: family) { words.formUnion(family) }
        return words.filter { !$0.isEmpty }
    }

    private static func ranges(of word: String, in text: NSString) -> [NSRange] {
        var found: [NSRange] = []
        var search = NSRange(location: 0, length: text.length)
        while search.length > 0 {
            let range = text.range(of: word, options: .caseInsensitive, range: search)
            guard range.location != NSNotFound, range.length > 0 else { break }
            found.append(range)
            search = NSRange(location: NSMaxRange(range), length: text.length - NSMaxRange(range))
        }
        return found
    }

    // "Since 14:05 UTC": a clock time led by a word that places it. The leading word is
    // kept, since "since" and "at" ask the agent for different windows, and the zone is
    // kept only when one was written. Nothing is assumed about one that was not.
    static func timeWindow(in text: String) -> String? {
        guard let match = text.firstMatch(of: timePattern) else { return nil }
        let lead = String(match.output.1)
        let time = String(match.output.2)
        let zone = match.output.3.map { " " + String($0).uppercased() } ?? ""
        return lead.prefix(1).uppercased() + lead.dropFirst().lowercased() + " " + time + zone
    }

    // The first eight characters and the last four, which is how a trace id is read back
    // in a conversation: enough to tell two apart, short enough for a chip.
    static func shortened(_ traceID: String) -> String {
        guard traceID.count > 14 else { return traceID }
        return String(traceID.prefix(8)) + "…" + String(traceID.suffix(4))
    }

    // Built on each use: a regex is not safe to share between threads.
    private static var timePattern: Regex<(Substring, Substring, Substring, Substring?)> {
        /\b(since|at|around|from|after|before)\s+(?:about\s+|around\s+|roughly\s+)?(\d{1,2}:\d{2})(?:\s*(UTC|GMT|Z|BST|CET|CEST|WET|WEST|EET|EEST|EST|EDT|CST|CDT|PST|PDT))?\b/
            .ignoresCase()
    }

    // Three numbers with dots between, and nothing dotted on either side, so the first
    // three parts of an IP address are not read as a release.
    private static var versionPattern: Regex<(Substring, Substring)> {
        /(?:^|[^\d.])(\d+\.\d+\.\d+)(?![\d.])/
    }
}

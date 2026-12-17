import Foundation
import Yams

// The slash commands a session can be sent, gathered for one agent in one folder.
//
// The three CLIs agree on the shape of a command - a markdown file whose words become
// the prompt - and on nothing else. They keep them in different folders, call them
// different things, and only Claude Code recognises one when it arrives in a headless
// prompt. Codex and Copilot read the line as ordinary text and go looking for a file
// named after it, so for those two the app puts the words in the prompt itself.
package struct AgentCommand: Identifiable, Equatable, Sendable {
    package enum Scope: Equatable, Sendable {
        // The app answers it, whichever agent the session runs on.
        case app
        // The CLI answers it.
        case builtIn
        // A file in the person's own folder, offered in every project.
        case user
        // A file in the checkout, offered only to sessions working there.
        case project
        // Part of a plugin the CLI loads, named after the plugin.
        case plugin
    }

    package let name: String
    package let summary: String
    package let scope: Scope
    // The file the words come from, for the commands that have one.
    package var file: URL?

    package init(name: String, summary: String, scope: Scope, file: URL? = nil) {
        self.name = name
        self.summary = summary
        self.scope = scope
        self.file = file
    }

    package var id: String { name }
    package var typed: String { "/\(name)" }

    // Whether the agent still acts on it when it is named later in a prompt, which is the
    // case for a skill or a command file the agent picks up while it reads. The app's own
    // commands are caught only at the front, and the CLI's built-ins only run as the
    // first word.
    package func worksMidPrompt(for agent: AgentKind) -> Bool {
        guard agent.readsCommandsMidPrompt else { return false }
        return switch scope {
        case .user, .project, .plugin: true
        case .app, .builtIn: false
        }
    }
}

package enum AgentCommands {
    // Everything a session on this agent can be offered, in the order the agent settles a
    // name it finds twice: what the app answers, then the folders the CLI reads, and last
    // what the CLI ships. A name found twice is the first copy's, so a file someone wrote
    // takes the name over the CLI's own command of that name. The app's own are the
    // exception, since those are answered here before a prompt is ever sent.
    package static func all(for agent: AgentKind, workingDirectories: [String],
                    home: URL = FileManager.default.homeDirectoryForCurrentUser,
                    environment: [String: String] = ProcessInfo.processInfo.environment)
        -> [AgentCommand] {
        var found = appCommands(for: agent)
        var taken = Set(found.map(\.name))
        for folder in folders(for: agent, home: home, workingDirectories: workingDirectories,
                              environment: environment) {
            let commands = switch folder.holds {
            case .commands: onDisk(in: folder.url, scope: folder.scope, namespace: folder.namespace)
            case .skills: skills(in: folder.url, scope: folder.scope, namespace: folder.namespace)
            }
            for command in commands where taken.insert(command.name).inserted {
                found.append(command)
            }
        }
        for command in builtIns(for: agent) where taken.insert(command.name).inserted {
            found.append(command)
        }
        return found
    }

    // What the app intercepts rather than passing on. Compaction and planning are Claude
    // Code's alone: the other two make room as they go and the app says so when asked, and
    // only Claude Code has a plan mode a headless run can start in. So is the advisor,
    // which the app sets for the session rather than letting Claude Code save it for
    // every session.
    package static func appCommands(for agent: AgentKind) -> [AgentCommand] {
        var commands = [AgentCommand(name: "clear",
                                     summary: "Start a fresh conversation in the same folder",
                                     scope: .app),
                    AgentCommand(name: "btw",
                                 summary: "Ask a quick side question without adding it to the conversation",
                                 scope: .app)]
        if agent == .claudeCode {
            commands.append(AgentCommand(name: "compact",
                                         summary: "Summarise the conversation so far and carry on from it",
                                         scope: .app))
            commands.append(AgentCommand(name: "plan",
                                         summary: "Plan the work first and change nothing until the plan is approved",
                                         scope: .app))
        }
        if agent.takesAdvisor {
            commands.append(AgentCommand(name: "advisor",
                                         summary: "Pick the model this session consults: opus, sonnet, fable, off, claude or default",
                                         scope: .app))
        }
        return commands
    }

    // Only the commands the CLI answers in a headless prompt. Most of what a CLI offers
    // belongs to its own terminal window - picking a model, reading usage - and arrives
    // here as a line of text the agent has to guess at, so none of those are offered.
    package static func builtIns(for agent: AgentKind) -> [AgentCommand] {
        switch agent {
        case .claudeCode:
            [AgentCommand(name: "init", summary: "Write a CLAUDE.md for this codebase", scope: .builtIn),
             AgentCommand(name: "review", summary: "Review a pull request", scope: .builtIn),
             AgentCommand(name: "security-review", summary: "Review the current changes for security problems",
                          scope: .builtIn)]
        case .codex, .copilot, .kiro, .opencode:
            []
        }
    }

    package struct Folder: Equatable, Sendable {
        package enum Holds: Equatable, Sendable {
            // Markdown files, each one a command.
            case commands
            // A folder per skill, each holding a SKILL.md.
            case skills
        }

        package let url: URL
        package let scope: AgentCommand.Scope
        package let holds: Holds
        // Put in front of every name found here, as a plugin's name is.
        package var namespace: String? = nil

        package init(url: URL, scope: AgentCommand.Scope, holds: Holds, namespace: String? = nil) {
            self.url = url
            self.scope = scope
            self.holds = holds
            self.namespace = namespace
        }
    }

    // Where each CLI keeps the commands people write. A workspace session works in
    // several checkouts at once, so each of them is asked.
    package static func folders(for agent: AgentKind, home: URL, workingDirectories: [String],
                        environment: [String: String] = ProcessInfo.processInfo.environment)
        -> [Folder] {
        let roots = workingDirectories.map { URL(fileURLWithPath: $0) }
        switch agent {
        case .claudeCode:
            let base = agent.configDirectory(environment: environment, home: home)
            // Claude settles a skill's name the other way round from a command's: your own
            // skill over the project's, and a skill over any command of the same name.
            return [Folder(url: base.appendingPathComponent("skills"), scope: .user, holds: .skills)]
                + roots.map { Folder(url: $0.appendingPathComponent(".claude/skills"), scope: .project,
                                     holds: .skills) }
                + roots.map { Folder(url: $0.appendingPathComponent(".claude/commands"), scope: .project,
                                     holds: .commands) }
                + [Folder(url: base.appendingPathComponent("commands"), scope: .user, holds: .commands)]
                + pluginFolders(base: base, lead: roots.first)
        case .codex:
            let base = agent.configDirectory(environment: environment, home: home)
            return [Folder(url: base.appendingPathComponent("prompts"), scope: .user, holds: .commands)]
        case .copilot:
            return roots.map { Folder(url: $0.appendingPathComponent(".github/prompts"), scope: .project,
                                      holds: .commands) }
                + [Folder(url: home.appendingPathComponent(".copilot/prompts"), scope: .user, holds: .commands)]
        case .kiro:
            // Kiro offers each skill as a command too, the marketplace's included.
            let base = agent.configDirectory(environment: environment, home: home)
            return roots.map { Folder(url: $0.appendingPathComponent(".kiro/prompts"), scope: .project,
                                      holds: .commands) }
                + [Folder(url: base.appendingPathComponent("prompts"), scope: .user, holds: .commands)]
                + roots.map { Folder(url: $0.appendingPathComponent(".kiro/skills"), scope: .project,
                                     holds: .skills) }
                + [Folder(url: base.appendingPathComponent("skills"), scope: .user, holds: .skills)]
        case .opencode:
            // OpenCode offers each skill as a command too, the marketplace's included.
            let base = agent.configDirectory(environment: environment, home: home)
            return roots.map { Folder(url: $0.appendingPathComponent(".opencode/commands"), scope: .project,
                                      holds: .commands) }
                + [Folder(url: base.appendingPathComponent("commands"), scope: .user, holds: .commands)]
                + roots.map { Folder(url: $0.appendingPathComponent(".opencode/skills"), scope: .project,
                                     holds: .skills) }
                + [Folder(url: base.appendingPathComponent("skills"), scope: .user, holds: .skills)]
        }
    }

    // The plugins Claude loads in the lead checkout, which is the folder it runs in. A
    // plugin counts when it is switched on in the person's settings or the checkout's,
    // the nearer setting winning, and is installed either for everyone or for this
    // project. A worktree belongs to the project of the checkout it came from, and that
    // checkout's path is the one a project install records.
    package static func pluginFolders(base: URL, lead: URL?) -> [Folder] {
        var enabled: [String: Bool] = [:]
        for file in claudeSettingsFiles(base: base, lead: lead) {
            for (key, value) in jsonObject(at: file)?["enabledPlugins"] as? [String: Any] ?? [:] {
                if let on = value as? Bool { enabled[key] = on }
            }
        }

        let installed = jsonObject(at: base.appendingPathComponent("plugins/installed_plugins.json"))?["plugins"]
            as? [String: Any] ?? [:]
        let project = lead.map { [$0, mainCheckout(of: $0)].map { $0.resolvingSymlinksInPath().path } } ?? []
        var folders: [Folder] = []
        for key in enabled.filter(\.value).keys.sorted() {
            let installs = installed[key] as? [[String: Any]] ?? []
            let forProject = installs.first { install in
                ["project", "local"].contains(install["scope"] as? String)
                    && (install["projectPath"] as? String).map {
                        project.contains(URL(fileURLWithPath: $0).resolvingSymlinksInPath().path)
                    } == true
            }
            guard let install = forProject ?? installs.first(where: { $0["scope"] as? String == "user" }),
                  let path = install["installPath"] as? String else { continue }
            let root = URL(fileURLWithPath: path)
            let name = jsonObject(at: root.appendingPathComponent(".claude-plugin/plugin.json"))?["name"] as? String
                ?? String(key.prefix { $0 != "@" })
            folders += [Folder(url: root.appendingPathComponent("skills"), scope: .plugin, holds: .skills,
                               namespace: name),
                        Folder(url: root.appendingPathComponent("commands"), scope: .plugin, holds: .commands,
                               namespace: name)]
        }
        return folders
    }

    // The settings files Claude reads in the folder it runs in, farthest first, so a
    // later file overrides an earlier one.
    package static func claudeSettingsFiles(base: URL, lead: URL?) -> [URL] {
        var files = [base.appendingPathComponent("settings.json")]
        if let lead {
            files += [lead.appendingPathComponent(".claude/settings.json"),
                      lead.appendingPathComponent(".claude/settings.local.json")]
        }
        return files
    }

    private static func jsonObject(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    // A linked worktree's .git is a file that points into the main checkout's .git
    // folder, and the commondir file there leads back to it. A submodule's pointer has
    // no commondir, so it stays its own checkout.
    package static func mainCheckout(of checkout: URL) -> URL {
        guard let pointer = try? String(contentsOf: checkout.appendingPathComponent(".git"), encoding: .utf8),
              pointer.hasPrefix("gitdir:") else { return checkout }
        let target = String(pointer.dropFirst("gitdir:".count)).trimmed
        let gitDirectory = target.hasPrefix("/") ? URL(fileURLWithPath: target)
                                                 : checkout.appendingPathComponent(target)
        guard let common = (try? String(contentsOf: gitDirectory.appendingPathComponent("commondir"),
                                        encoding: .utf8))?.trimmed
        else { return checkout }
        let shared = (common.hasPrefix("/") ? URL(fileURLWithPath: common)
                                            : gitDirectory.appendingPathComponent(common)).standardizedFileURL
        return shared.lastPathComponent == ".git" ? shared.deletingLastPathComponent() : checkout
    }

    // The markdown files in one folder. Subfolders name what they hold, the way all three
    // CLIs read them, so `review/api.md` is `/review:api`.
    package static func onDisk(in folder: URL, scope: AgentCommand.Scope,
                       namespace: String? = nil) -> [AgentCommand] {
        let files = FileManager.default
        guard let walker = files.enumerator(at: folder,
                                            includingPropertiesForKeys: [.isRegularFileKey],
                                            options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }

        // Both sides resolved, since a folder under /var is handed back as /private/var
        // and the two spellings would not line up.
        let base = folder.resolvingSymlinksInPath().pathComponents
        var found: [AgentCommand] = []
        for case let url as URL in walker where url.pathExtension.lowercased() == "md" {
            guard let plain = commandName(of: url, under: base) else { continue }
            let name = namespace.map { "\($0):\(plain)" } ?? plain
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            found.append(AgentCommand(name: name, summary: summary(of: text, named: name),
                                      scope: scope, file: url))
        }
        return found.sorted { $0.name < $1.name }
    }

    // One folder per skill, holding a SKILL.md. The folder is often a link to a skill kept
    // in another checkout, so it is read where the link points rather than checked
    // against the folder it sits in, the way a command file is. Claude names a skill after
    // its folder, even when the front matter gives it some other name.
    package static func skills(in folder: URL, scope: AgentCommand.Scope,
                       namespace: String? = nil) -> [AgentCommand] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        var found: [AgentCommand] = []
        for entry in entries {
            let file = entry.appendingPathComponent("SKILL.md")
            guard let text = try? String(contentsOf: file, encoding: .utf8),
                  // Claude keeps these for itself and leaves them out of its own menu.
                  frontMatterValue("user-invocable", in: text)?.lowercased() != "false"
            else { continue }
            let name = namespace.map { "\($0):\(entry.lastPathComponent)" } ?? entry.lastPathComponent
            found.append(AgentCommand(name: name, summary: summary(of: text, named: name),
                                      scope: scope, file: file))
        }
        return found.sorted { $0.name < $1.name }
    }

    private static func commandName(of url: URL, under base: [String]) -> String? {
        let whole = url.resolvingSymlinksInPath().pathComponents
        guard whole.count > base.count, Array(whole.prefix(base.count)) == base else { return nil }
        let parts = Array(whole.dropFirst(base.count))
        guard var last = parts.last else { return nil }
        last = (last as NSString).deletingPathExtension
        // VS Code's naming for the same thing, which Copilot also reads.
        if last.lowercased().hasSuffix(".prompt") { last = String(last.dropLast(7)) }
        let name = (parts.dropLast() + [last]).joined(separator: ":")
        return name.isBlank ? nil : name
    }

    // MARK: - Reading a command file

    // The line under the name in the menu. A file that says what it is in its front
    // matter is taken at its word; otherwise the first line of the prompt stands in,
    // which is usually the sentence that explains it anyway.
    package static func summary(of text: String, named name: String) -> String {
        if let described = frontMatterValue("description", in: text) { return described }
        let first = body(of: text)
            .split(whereSeparator: \.isNewline)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?
            .trimmingCharacters(in: CharacterSet(charactersIn: "# *>-").union(.whitespaces)) ?? ""
        guard !first.isBlank else { return name }
        return first.count > 120 ? String(first.prefix(120)) + "…" : first
    }

    // The prompt itself, with the front matter block taken off the top. Everything in
    // that block is for the CLI that reads it, so none of it belongs in a prompt.
    package static func body(of text: String) -> String {
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard let close = frontMatterEnd(lines)
        else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        lines.removeSubrange(0...close)
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func frontMatterEnd(_ lines: [Substring]) -> Int? {
        guard lines.first?.trimmedLine == "---" else { return nil }
        return lines.dropFirst().firstIndex { $0.trimmedLine == "---" }
    }

    // Only top-level keys count, so a `description` kept under `metadata` does not
    // describe the file. The menu shows one line, so a value folded or written over
    // several lines is joined with spaces.
    private static func frontMatterValue(_ key: String, in text: String) -> String? {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard let close = frontMatterEnd(lines) else { return nil }
        let block = lines[1..<close]
        let value: String?
        // The basic resolver keeps every value as text, so `false` and `No` are read the
        // same way whatever the YAML version would make of them.
        if let mapping = (try? Yams.compose(yaml: block.joined(separator: "\n"), .basic))?.mapping {
            value = mapping.first { $0.key.string?.lowercased() == key }?.value.scalar?.string
        } else {
            value = looseValue(key, in: block)
        }
        let line = value?.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line?.isBlank == false ? line : nil
    }

    // People write front matter by hand, and a colon inside a plain value, as in
    // `description: Use when: the build fails`, is not valid YAML. The CLIs still read
    // such a file, so it falls back to taking each top-level line as written.
    private static func looseValue(_ key: String, in block: ArraySlice<Substring>) -> String? {
        for line in block where line.indentation == 0 {
            guard let colon = line.firstIndex(of: ":"),
                  line[..<colon].trimmedLine.lowercased() == key else { continue }
            let value = line[line.index(after: colon)...].trimmedLine
            if let quote = value.first, "\"'".contains(quote), value.count > 1, value.last == quote {
                return String(value.dropFirst().dropLast())
            }
            return value
        }
        return nil
    }

    // MARK: - Standing in for a CLI that does not expand its own commands

    // The prompt to send for a typed command, or nil when the line is not one the app
    // knows a file for and should travel as it was typed.
    package static func expansion(of text: String, in commands: [AgentCommand]) -> String? {
        let line = text.trimmed
        guard line.hasPrefix("/") else { return nil }
        let parts = line.dropFirst().split(separator: " ", maxSplits: 1,
                                           omittingEmptySubsequences: false).map(String.init)
        guard let name = parts.first?.lowercased(), !name.isEmpty,
              let command = commands.first(where: { $0.name.lowercased() == name }),
              let file = command.file,
              let contents = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let arguments = parts.count > 1 ? parts[1].trimmed : ""
        return filled(body(of: contents), with: arguments)
    }

    // The placeholders every CLI supports in a command file: all of what was typed after
    // the name, or one word of it at a time. A file that asks for neither still gets the
    // words, since they were typed for a reason.
    package static func filled(_ body: String, with arguments: String) -> String {
        let words = arguments.split(whereSeparator: \.isWhitespace).map(String.init)
        var filled = body
        var asked = body.contains("$ARGUMENTS")
        filled = filled.replacingOccurrences(of: "$ARGUMENTS", with: arguments)
        for index in 1...9 {
            let placeholder = "$\(index)"
            guard filled.contains(placeholder) else { continue }
            asked = true
            filled = filled.replacingOccurrences(of: placeholder,
                                                 with: index <= words.count ? words[index - 1] : "")
        }
        guard !asked, !arguments.isBlank else { return filled.trimmed }
        return "\(filled.trimmed)\n\n\(arguments)"
    }
}

private extension Substring {
    package var trimmedLine: String { trimmingCharacters(in: .whitespaces) }
    package var indentation: Int { prefix { $0 == " " || $0 == "\t" }.count }
}

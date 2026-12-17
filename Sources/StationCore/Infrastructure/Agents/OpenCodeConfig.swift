import Foundation

// The settings OpenCode is started with, passed in `OPENCODE_CONFIG_CONTENT`. OpenCode
// reads that last, over its own files, and its permissions are one ordered list where the
// last rule that matches wins.
//
// Out of the box OpenCode lets every tool run without asking. A session needs it to ask,
// so the app's question card and access mode decide. The app's rules go first, and the
// person's own rules are put back after them, since the injected list would otherwise
// hide them. So whatever they allow or deny in OpenCode still holds, and only
// OpenCode's built-in "allow everything" is replaced.
package enum OpenCodeConfig {
    // Looking around never changes anything, so it never asks. Reading a secrets file
    // still asks, as it does in OpenCode out of the box.
    package static let quietActions = ["read", "grep", "glob", "list", "question", "todowrite", "skill"]

    package static let environmentVariable = "OPENCODE_CONFIG_CONTENT"

    // The settings for a session: every step asks unless it only looks around, or the
    // person's own rules say otherwise.
    package static func session(directory: String,
                        environment: [String: String] = ProcessInfo.processInfo.environment,
                        home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let rules = [rule("*", "ask")] + quietActions.map { rule($0, "allow") } + secretReads
            + personalRules(directory: directory, environment: environment, home: home)
        return content(["permissions": rules, "autoupdate": false])
    }

    // The settings for a one-shot run, which must not change anything. A review may look
    // around; an answer such as a prompt suggestion gets nothing at all. These rules come
    // last and nothing follows them, so no saved allowance can loosen them.
    package static func oneShot(readsFiles: Bool) -> String {
        var rules = [rule("*", "deny")]
        if readsFiles {
            // Nobody is there to answer, so a secrets file that would ask is refused.
            rules += ["read", "grep", "glob", "list"].map { rule($0, "allow") }
                + [rule("read", "deny", resource: "*.env"), rule("read", "deny", resource: "*.env.*"),
                   rule("read", "allow", resource: "*.env.example")]
        }
        return content(["permissions": rules, "autoupdate": false])
    }

    // The rules in the person's own OpenCode files, global first and then the project's,
    // in the order OpenCode reads them. A file that cannot be read adds nothing.
    package static func personalRules(directory: String,
                              environment: [String: String] = ProcessInfo.processInfo.environment,
                              home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [[String: String]] {
        let global = AgentKind.opencode.configDirectory(environment: environment, home: home)
        let project = URL(fileURLWithPath: directory, isDirectory: true)
        var files = ["config.json", "opencode.json", "opencode.jsonc"].map { global.appendingPathComponent($0) }
        if let custom = environment["OPENCODE_CONFIG"], !custom.isEmpty {
            files.append(URL(fileURLWithPath: custom))
        }
        files += ["opencode.json", "opencode.jsonc"].map { project.appendingPathComponent($0) }
        files += ["opencode.json", "opencode.jsonc"].map {
            project.appendingPathComponent(".opencode").appendingPathComponent($0)
        }
        return files.flatMap(rules(in:))
    }

    package static func rules(in file: URL) -> [[String: String]] {
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: Data(plainJSON(text).utf8))) as? [String: Any]
        else { return [] }
        return (object["permissions"] as? [[String: Any]] ?? []).compactMap { raw in
            guard let action = raw["action"] as? String, let effect = raw["effect"] as? String,
                  ["allow", "ask", "deny"].contains(effect) else { return nil }
            return rule(action, effect, resource: raw["resource"] as? String ?? "*")
        }
    }

    // OpenCode's files may hold comments and trailing commas, which plain JSON does not
    // allow. Both are taken out, leaving anything inside a string alone.
    package static func plainJSON(_ text: String) -> String {
        var output = ""
        var characters = Array(text)[...]
        var inString = false
        while let character = characters.popFirst() {
            if inString {
                output.append(character)
                if character == "\\", let next = characters.popFirst() { output.append(next) }
                else if character == "\"" { inString = false }
                continue
            }
            switch (character, characters.first) {
            case ("\"", _):
                inString = true
                output.append(character)
            case ("/", "/"):
                while let next = characters.first, !next.isNewline { characters.removeFirst() }
            case ("/", "*"):
                characters.removeFirst()
                while let next = characters.popFirst() {
                    if next == "*", characters.first == "/" {
                        characters.removeFirst()
                        break
                    }
                }
            case (",", _):
                // A comma with nothing but space before a closing bracket.
                let close = characters.first { !$0.isWhitespace }
                if close == "}" || close == "]" { continue }
                output.append(character)
            default:
                output.append(character)
            }
        }
        return output
    }

    private static let secretReads = [rule("read", "ask", resource: "*.env"),
                                      rule("read", "ask", resource: "*.env.*"),
                                      rule("read", "allow", resource: "*.env.example")]

    private static func rule(_ action: String, _ effect: String, resource: String = "*") -> [String: String] {
        ["action": action, "resource": resource, "effect": effect]
    }

    private static func content(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

import Foundation
#if canImport(AppKit)
import AppKit
#endif

package enum ShortcutKind: String, Codable, CaseIterable, Sendable {
    case command
    case prompt

    package var title: String { self == .command ? "Command" : "Prompt" }
    package var icon: String { self == .command ? "terminal" : "text.quote" }
}

package struct Shortcut: Identifiable, Codable, Equatable, Sendable {
    package let id: UUID
    package var name: String
    package var text: String
    package var kind: ShortcutKind
    // An SF Symbol drawn beside the name, and nil for a shortcut that goes by its name
    // alone. Only a symbol the system can render is kept, so a file naming one this
    // build does not have leaves the shortcut without an icon rather than with a gap.
    package var icon: String?
    // A nil owner makes the shortcut available in every project.
    package var projectID: UUID?
    package var availableInAllProjects: Bool

    package init(id: UUID = UUID(), name: String, text: String, kind: ShortcutKind = .command,
         icon: String? = nil, projectID: UUID? = nil, availableInAllProjects: Bool = false) {
        self.id = id
        self.name = name
        self.text = text
        self.kind = kind
        self.icon = Self.drawableIcon(icon)
        self.projectID = availableInAllProjects ? nil : projectID
        self.availableInAllProjects = availableInAllProjects || projectID == nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, icon, projectID, availableInAllProjects
        case text = "command"
    }

    // Records without a kind are commands. Ownerless records join the global library;
    // project ownership, text and icons survive that migration.
    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try container.decode(UUID.self, forKey: .id),
                  name: try container.decode(String.self, forKey: .name),
                  text: try container.decode(String.self, forKey: .text),
                  kind: try container.decodeIfPresent(ShortcutKind.self, forKey: .kind) ?? .command,
                  icon: try container.decodeIfPresent(String.self, forKey: .icon),
                  projectID: try container.decodeIfPresent(UUID.self, forKey: .projectID),
                  availableInAllProjects: try container.decodeIfPresent(
                    Bool.self, forKey: .availableInAllProjects) ?? false)
    }

    // A shared command with no icon falls back to the globe to show its wider scope.
    package var glyph: String? {
        if let icon { return icon }
        return availableInAllProjects ? "globe" : nil
    }

    // The folder this run happens in. A project shortcut or a shared Mac shortcut falls
    // back to the checkout, which is what it means for a project with nothing open:
    // there is no worktree in front of you, so the folder the worktrees come from is the
    // honest answer.
    package func directory(projectPath: String?, workspacePath: String? = nil) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard projectID != nil || availableInAllProjects else { return home }
        return workspacePath ?? projectPath ?? home
    }
}

// One shortcut in one folder. The same project shortcut can be running in two worktrees
// at once, and each of those runs has its own state and its own output, so a run is only
// identified by both together.
package struct ShortcutRun: Hashable, Sendable {
    package let shortcutID: Shortcut.ID
    package let directory: String

    package init(_ shortcutID: Shortcut.ID, in directory: String) {
        self.shortcutID = shortcutID
        self.directory = directory
    }
}

// The screen an output drawer is docked on. A project overview and each session in it are
// separate screens, so each one remembers the run it is showing.
package enum ShortcutScope: Hashable {
    case project(UUID)
    case session(UUID)

    // A workspace screen has no shortcut chips, so nothing is ever filed under one.
    package init?(_ owner: RemovedOwner) {
        switch owner {
        case .project(let id): self = .project(id)
        case .session(let id): self = .session(id)
        case .workspace: return nil
        }
    }
}

// One shortcut as it is offered in a group of projects. Shared shortcuts have no project
// of their own, so the project records the checkout they will run in.
package struct ShortcutPlacement: Identifiable, Equatable, Sendable {
    package let shortcut: Shortcut
    package let projectID: UUID

    package init(shortcut: Shortcut, projectID: UUID) {
        self.shortcut = shortcut
        self.projectID = projectID
    }

    package var id: Shortcut.ID { shortcut.id }
}

extension Shortcut {
    // A name that came from a saved file or a site configuration rather than from the
    // picker. A symbol this build does not have would draw as an empty gap, so anything
    // the system cannot render is treated as no icon at all. Without AppKit there is
    // nothing to ask, so a name is kept as it is.
    package static func drawableIcon(_ symbol: String?) -> String? {
        guard let symbol = symbol?.trimmed, !symbol.isEmpty else { return nil }
        #if canImport(AppKit)
        guard NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil else { return nil }
        #endif
        return symbol
    }
}

import AppKit
import SwiftUI
import StationCore

struct ArtifactTemplate: Equatable, Sendable {
    let skillName: String
    let directory: URL
    let displayName: String
    let kind: String

    static func parse(_ line: String) -> Self? {
        guard case .attributes(let fields) = TranscriptDirective.read(line, named: "artifact-template"),
              let skill = fields["skill_name"], !skill.isEmpty,
              skill.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }),
              let name = fields["display_name"]?.trimmed, !name.isEmpty,
              let kind = fields["artifact_kind"]?.trimmed, !kind.isEmpty,
              let path = fields["skill_directory"],
              [name, kind, path].allSatisfy({ !$0.contains(where: \.isNewline) }),
              path.hasPrefix("/") || path.hasPrefix("~/"), !path.hasPrefix("//") else { return nil }
        return Self(skillName: skill, directory: URL(fileURLWithPath: (path as NSString).expandingTildeInPath),
                    displayName: name, kind: kind)
    }

    var label: String {
        switch kind {
        case "document": "Document template"
        case "presentation": "Presentation template"
        case "spreadsheet": "Spreadsheet template"
        case "google-docs": "Google Docs template"
        case "google-slides": "Google Slides template"
        case "google-sheets": "Google Sheets template"
        case "image": "Image template"
        case "email": "Email template"
        case "slack": "Slack template"
        case "site": "Site template"
        default: "Template"
        }
    }

    var icon: String {
        switch kind {
        case "document", "google-docs": "doc.text"
        case "presentation", "google-slides": "rectangle.on.rectangle"
        case "spreadsheet", "google-sheets": "tablecells"
        case "image": "photo"
        case "email": "envelope"
        case "slack": "bubble.left.and.bubble.right"
        case "site": "globe"
        default: "doc.on.doc"
        }
    }
}

struct ArtifactTemplateCard: View {
    let template: ArtifactTemplate
    @Environment(\.showExternalNote) private var showExternalNote
    @State private var available: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(alignment: .top, spacing: Space.lg) {
                IconBadge(icon: template.icon, side: ControlHeight.xl)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(verbatim: template.displayName)
                        .scaledText(Typography.Size.body, .semibold)
                        .textSelection(.enabled)
                    Text(template.label)
                        .scaledText(Typography.Size.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("Use $\(template.skillName) in your next prompt.")
                .scaledText(Typography.Size.detail)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            FlowRow(spacing: Space.lg) {
                CopyButton("Copy template mention") { "$\(template.skillName)" }
                if available == true {
                    InlineLink(title: "Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([template.directory])
                        showExternalNote.show?("Revealed the template in Finder", "folder")
                    }
                } else if available == false {
                    Text("Template folder is unavailable")
                        .scaledText(Typography.Size.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(Space.card)
        .cardSurface()
        .transition(.fadeIn)
        .task(id: template.directory) {
            let directory = template.directory
            available = await Task.detached {
                (try? directory.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            }.value
        }
    }
}

import Foundation

// The deployments the app knows. MCP servers are tagged with one of these, Dispatch keeps
// sign-in settings for each, and a diagnosis treats the dangerous ones as read-only.
package struct DeployEnvironment: Sendable, Equatable, Identifiable {
    package let name: String
    package let title: String
    // Set on anything a mistake would be felt in, so a session there is told to keep
    // every check read-only.
    package let isDangerous: Bool

    package init(name: String, title: String, isDangerous: Bool = false) {
        self.name = name
        self.title = title
        self.isDangerous = isDangerous
    }

    package var id: String { name }

    package static let all = [
        DeployEnvironment(name: "staging", title: "Staging"),
        DeployEnvironment(name: "production", title: "Production", isDangerous: true),
    ]

    package static func named(_ name: String) -> DeployEnvironment? {
        all.first { $0.name == name }
    }
}

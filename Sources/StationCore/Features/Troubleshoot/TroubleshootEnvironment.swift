import Foundation

// One of the deployments the site file names, as a diagnosis sees it.
package struct TroubleshootEnvironment: Identifiable, Equatable, Sendable {
    package let name: String
    package let title: String
    package let isDangerous: Bool

    package init(name: String, title: String, isDangerous: Bool = false) {
        self.name = name
        self.title = title
        self.isDangerous = isDangerous
    }

    package init(_ environment: SiteDefaults.Environment) {
        self.init(name: environment.name,
                  title: environment.label,
                  isDangerous: environment.isDangerous)
    }

    package var id: String { name }

    // The prompt gets the name the deployment goes by as well as its label, since "prd"
    // is what the agent will meet in URLs and namespaces while "Prod" is only on screen.
    package var promptTitle: String {
        title.lowercased() == name.lowercased() ? name : "\(title) (\(name))"
    }

    package static func all(in defaults: SiteDefaults = .current) -> [TroubleshootEnvironment] {
        defaults.deployEnvironments.map(TroubleshootEnvironment.init)
    }

    package static func live(in defaults: SiteDefaults = .current) -> [TroubleshootEnvironment] {
        all(in: defaults).filter(\.isDangerous)
    }
}

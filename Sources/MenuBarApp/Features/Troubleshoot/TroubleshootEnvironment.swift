import Foundation

// One of the deployments the site file names, as a diagnosis sees it.
struct TroubleshootEnvironment: Identifiable, Equatable, Sendable {
    let name: String
    let title: String
    let isDangerous: Bool

    init(name: String, title: String, isDangerous: Bool = false) {
        self.name = name
        self.title = title
        self.isDangerous = isDangerous
    }

    init(_ environment: SiteDefaults.Environment) {
        self.init(name: environment.name,
                  title: environment.label,
                  isDangerous: environment.isDangerous)
    }

    var id: String { name }

    // The prompt gets the name the deployment goes by as well as its label, since "prd"
    // is what the agent will meet in URLs and namespaces while "Prod" is only on screen.
    var promptTitle: String {
        title.lowercased() == name.lowercased() ? name : "\(title) (\(name))"
    }

    static func all(in defaults: SiteDefaults = .current) -> [TroubleshootEnvironment] {
        defaults.deployEnvironments.map(TroubleshootEnvironment.init)
    }

    static func live(in defaults: SiteDefaults = .current) -> [TroubleshootEnvironment] {
        all(in: defaults).filter(\.isDangerous)
    }
}

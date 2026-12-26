import Foundation

// What every Grafana server is launched and configured with, whatever instance it points
// at. The instances themselves are not the app's to know, so the person adding a server
// gives its address and token.
package enum Grafana {
    package static let namePrefix = "grafana-"
    package static let command = "mcp-grafana"
    package static let urlKey = "GRAFANA_URL"
    package static let tokenKey = "GRAFANA_SERVICE_ACCOUNT_TOKEN"

    // Pull the environment back out of a "grafana-<scope>-<env>" name. Reading the name
    // means a server somebody added by hand is labelled too.
    // The environment is the last part and the scope is everything before it, so a scope
    // with a hyphen of its own, like "non-platform", still reads.
    package static func environment(from name: String) -> String? { parts(of: name)?.environment }

    package static func scope(from name: String) -> String? { parts(of: name)?.scope }

    package static func serverName(scope: String, environment: String) -> String {
        "\(namePrefix)\(scope)-\(environment)"
    }

    // The environment is read back as the part after the last hyphen, so it cannot hold a
    // hyphen of its own. The scope can.
    package static func problem(scope: String, environment: String) -> String? {
        if scope.isEmpty { return "Enter a scope, like edge or platform." }
        if environment.isEmpty { return "Enter an environment, like dev or prd." }
        if !ServerName.isValid(scope) || !ServerName.isValid(environment) {
            return "Scope and environment can only use letters, numbers, hyphens and underscores."
        }
        if environment.contains("-") { return "The environment can't hold a hyphen." }
        return nil
    }

    package static func server(scope: String, environment: String, url: String, token: String) -> Server {
        Server(name: serverName(scope: scope, environment: environment),
               command: command, args: [],
               env: [EnvVar(key: urlKey, value: url), EnvVar(key: tokenKey, value: token)],
               headers: [], disabled: false)
    }

    private static func parts(of name: String) -> (scope: String, environment: String)? {
        guard name.hasPrefix(namePrefix) else { return nil }
        let rest = name.dropFirst(namePrefix.count)
        guard let dash = rest.lastIndex(of: "-") else { return nil }
        let scope = String(rest[..<dash])
        let environment = String(rest[rest.index(after: dash)...])
        guard !scope.isEmpty, !environment.isEmpty else { return nil }
        return (scope, environment)
    }
}

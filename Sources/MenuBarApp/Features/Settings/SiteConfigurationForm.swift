import Foundation
import StationCore

enum SiteConfigurationForm: Identifiable {
    case editor(Section)
    case mcp

    enum Section {
        case environments
        case apiAccess

        var aspect: SiteConfigurationAspect {
            switch self {
            case .environments: .environments
            case .apiAccess: .apiAccess
            }
        }
    }

    var id: SiteConfigurationAspect {
        switch self {
        case .editor(let section): section.aspect
        case .mcp: .mcp
        }
    }

    static func cleaned(_ defaults: SiteDefaults,
                        aspect: SiteConfigurationForm) throws -> SiteDefaults {
        var result = defaults
        result.loadFailure = nil
        result.sourceURL = nil

        switch aspect {
        case .editor(.environments):
            result.environments = (result.environments ?? []).map {
                SiteDefaults.Environment(name: $0.name.trimmed,
                                         title: optional($0.title),
                                         danger: $0.isDangerous ? true : nil)
            }
            guard result.environments?.allSatisfy({ !$0.name.isEmpty }) == true else {
                throw ImportError("Every environment needs a name.")
            }
            let names = result.environments?.map(\.name) ?? []
            guard !names.isEmpty else {
                throw ImportError("Add at least one environment.")
            }
            guard Set(names).count == names.count else {
                throw ImportError("Environment names must be unique.")
            }

        case .editor(.apiAccess):
            if var oauth = result.dispatch?.oauth {
                oauth.authURL = optional(oauth.authURL)
                oauth.tokenURL = optional(oauth.tokenURL)
                oauth.clientID = optional(oauth.clientID)
                oauth.scope = optional(oauth.scope)
                oauth.callbackURL = optional(oauth.callbackURL)
                result.dispatch?.oauth = oauth

                let config = result.dispatchOAuth
                guard config.missing.isEmpty else {
                    throw ImportError("Fill in \(config.missing.joined(separator: ", ")).")
                }
            }
            removeEmptyDispatch(from: &result)

        case .mcp:
            let presets = (result.mcp?.presets ?? []).map(cleanedPreset)
            guard presets.allSatisfy({ !$0.name.isEmpty && $0.hasConnection }) else {
                throw ImportError("Every MCP preset needs a name and either a command or URL.")
            }
            let names = presets.map(\.name)
            guard Set(names).count == names.count else {
                throw ImportError("MCP preset names must be unique.")
            }
            for preset in presets {
                try validateValues(preset.env, in: preset.name)
                try validateValues(preset.headers, in: preset.name)
            }
            result.mcp = SiteDefaults.MCP(presets: presets)
        }

        return result
    }

    private static func optional(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmed
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func cleanedPreset(_ preset: SiteDefaults.MCP.Preset)
        -> SiteDefaults.MCP.Preset {
        SiteDefaults.MCP.Preset(
            name: preset.name.trimmed,
            title: optional(preset.title),
            serverType: optional(preset.serverType),
            environment: optional(preset.environment),
            command: optional(preset.command),
            args: preset.args?.map(\.trimmed).filter { !$0.isEmpty },
            url: optional(preset.url),
            type: optional(preset.type),
            env: cleanedValues(preset.env),
            headers: cleanedValues(preset.headers))
    }

    private static func cleanedValues(_ values: [SiteDefaults.MCP.Value]?)
        -> [SiteDefaults.MCP.Value]? {
        values?.map { .init(key: $0.key.trimmed, value: $0.value.trimmed) }
    }

    private static func validateValues(_ values: [SiteDefaults.MCP.Value]?,
                                       in preset: String) throws {
        let values = values ?? []
        guard values.allSatisfy({ !$0.key.isEmpty }) else {
            throw ImportError("Every environment variable and header in \(preset) needs a key.")
        }
        guard Set(values.map(\.key)).count == values.count else {
            throw ImportError("Environment variable and header keys must be unique within \(preset).")
        }
    }

    private static func removeEmptyDispatch(from defaults: inout SiteDefaults) {
        guard let dispatch = defaults.dispatch else { return }
        if dispatch.oauth == nil && dispatch.requests == nil {
            defaults.dispatch = nil
        }
    }
}

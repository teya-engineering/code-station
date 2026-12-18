import Testing
@testable import MenuBarApp
@testable import StationCore

struct SiteConfigurationFormTests {
    private let defaults = SiteDefaults(
        dispatch: .init(
            oauth: .init(grant: .clientCredentials, tokenURL: "https://id.example/token",
                         clientID: " team ", scope: " "),
            requests: [.init(name: "Health", url: "https://api.{{env}}.example/health")]),
        environments: [.init(name: " live ", title: " ", danger: true)],
        mcp: .init(presets: [.init(name: " logs ", command: " fetch-logs ")]),
        skills: .init(name: "Team", marketplace: "team", repository: "example/skills"),
        shortcuts: [.init(name: "Build", command: "make build", icon: "hammer")])

    @Test func cleaningEnvironmentsOnlyChangesEnvironments() throws {
        var expected = defaults
        expected.environments = [.init(name: "live", danger: true)]

        #expect(try SiteConfigurationForm.cleaned(defaults, aspect: .editor(.environments)) == expected)
    }

    @Test func cleaningAPIAccessOnlyChangesTheProvider() throws {
        var expected = defaults
        expected.dispatch?.oauth?.clientID = "team"
        expected.dispatch?.oauth?.scope = nil

        #expect(try SiteConfigurationForm.cleaned(defaults, aspect: .editor(.apiAccess)) == expected)
    }

    @Test func removingTheProviderKeepsAnExplicitlyEmptyRequestList() throws {
        let draft = SiteDefaults(dispatch: .init(requests: []))
        let cleaned = try SiteConfigurationForm.cleaned(draft, aspect: .editor(.apiAccess))

        #expect(SiteConfigurationPlan(cleaned).aspects == [.requests])
    }

    @Test func cleaningMCPOnlyChangesPresets() throws {
        var expected = defaults
        expected.mcp = .init(presets: [.init(name: "logs", command: "fetch-logs")])

        #expect(try SiteConfigurationForm.cleaned(defaults, aspect: .mcp) == expected)
    }
}

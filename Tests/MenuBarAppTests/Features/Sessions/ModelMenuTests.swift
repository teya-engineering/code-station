import Testing
@testable import MenuBarApp
@testable import StationCore

// What the menu behind the model pill shows.
struct ModelMenuTests {
    private func menu(model: String? = "opus", agent: AgentKind = .claudeCode, hasTurns: Bool = false) -> TileMenu {
        ModelMenu(agent: agent, options: ModelChoice.options(for: agent), model: model,
                  hasTurns: hasTurns).menu()
    }

    private func row(_ id: String, in menu: TileMenu) -> TileMenu.Row? {
        menu.rows.first { $0.id == id }
    }

    @Test func listsTheAgentsModelsInTheirOwnOrderAndChecksThePick() {
        let menu = menu(model: "sonnet")
        #expect(menu.rows.map(\.label) == ModelChoice.options(for: .claudeCode).map(\.title))
        #expect(menu.rows[menu.checked ?? -1].id == "sonnet")
        #expect(menu.summary.text == "From your next prompt, Sonnet does the work.")
    }

    @Test func everyRowCarriesAMarkAndAShortCaption() {
        let menu = menu(model: "sonnet")
        #expect(menu.rows.map(\.icon) == ModelChoice.claude.map { ModelChoice.symbol(of: $0.id) })
        #expect(menu.rows.map(\.caption) == ModelChoice.claude.map { $0.caption ?? $0.detail })
        #expect(menu.rows.allSatisfy { $0.caption?.isEmpty == false })
    }

    @Test func aModelOfNoKnownFamilyWearsAChipAndAFullIdItsFamilysMark() {
        #expect(ModelChoice.symbol(of: "gpt-5.4") == "cpu")
        #expect(ModelChoice.symbol(of: "claude-opus-5-5") == "music.note")
        #expect(ModelChoice.symbol(of: "gpt-5.6-sol") == "sun.max")
        // A family's letters inside another word are not the family.
        #expect(ModelChoice.symbol(of: "solar-1") == "cpu")
    }

    @Test func aCatalogModelWithNoCaptionShowsItsDetail() {
        let options = [ModelChoice.Option(id: "gpt-5.6-astra", title: "Astra", detail: "Fast.")]
        let menu = ModelMenu(agent: .codex, options: options, model: nil).menu()
        #expect(menu.rows.first?.caption == "Fast.")
    }

    @Test func aModelSetByItsFullIdGetsOneCheckedRow() throws {
        let menu = menu(model: "claude-opus-5-5")
        let custom = try #require(row("claude-opus-5-5", in: menu))
        #expect(custom.checked)
        #expect(custom.caption == "Named by its full id")
        #expect(menu.rows.filter(\.checked).count == 1)
    }

    @Test func theDefaultModelNamesTheAgent() {
        let menu = menu(model: nil, agent: .codex)
        #expect(menu.checked == 0)
        #expect(menu.summary.text == "From your next prompt, Codex's default model does the work.")
    }

    @Test func theCacheWarningShowsOnlyOnAnotherModelOnceThereAreTurns() {
        let fresh = menu()
        #expect(row("sonnet", in: fresh)?.hint.text == "The everyday balance of speed and depth.")
        let used = menu(hasTurns: true)
        #expect(row("sonnet", in: used)?.hint.text
                == "The everyday balance of speed and depth. A different model may not reuse the cached context.")
        #expect(row("opus", in: used)?.hint.text == "The strongest reasoning, and the slowest.")
    }

    @Test func picksReachTheSessionWithTheRowsOwnValue() {
        var models: [String?] = []
        let menu = ModelMenu(agent: .claudeCode, options: ModelChoice.claude, model: "sonnet")
            .menu(pickModel: { models.append($0) })
        row("default", in: menu)?.pick()
        row("haiku", in: menu)?.pick()
        #expect(models == [nil, "haiku"])
    }
}

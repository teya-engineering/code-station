import Testing
@testable import MenuBarApp
@testable import StationCore

// What the menu behind the model pill shows for each way a session's model and advisor
// can stand to each other.
struct ModelMenuTests {
    private func menu(model: String? = "opus", agent: AgentKind = .claudeCode, hasTurns: Bool = false,
                      advisor: ModelMenu.Advisor? = ModelMenu.Advisor(saved: .none)) -> PairedMenu {
        ModelMenu(agent: agent, options: ModelChoice.options(for: agent), model: model,
                  hasTurns: hasTurns, advisor: advisor).menu()
    }

    private func row(_ id: String, in column: PairedMenu.Column?) -> PairedMenu.Row? {
        column?.rows.first { $0.id == id }
    }

    @Test func bothColumnsListTheModelsStrongestFirst() {
        let menu = menu()
        #expect(menu.lead.rows.map(\.label) == ["Default", "Fable", "Opus", "Sonnet", "Haiku"])
        #expect(menu.partner?.rows.map(\.label) == ["Default", "Fable", "Opus", "Sonnet", "Off"])
    }

    @Test func noSavedAdvisorLeavesThePairUntied() {
        let menu = menu()
        #expect(menu.lead.checked == 2)
        #expect(menu.partner?.checked == 0)
        #expect(row("default", in: menu.partner)?.trail == "none")
        #expect(menu.tie == .none)
        #expect(menu.summary.text == "From your next prompt, Opus does the work. Claude Code's settings name no advisor, so none is asked.")
    }

    @Test func aSettingNotReadYetPromisesNothing() {
        let menu = menu(advisor: ModelMenu.Advisor())
        #expect(row("default", in: menu.partner)?.trail == nil)
        #expect(menu.summary.text == "From your next prompt, Opus does the work. The advisor follows Claude Code's settings.")
    }

    @Test func defaultNamesWhatClaudesSettingsPick() {
        let menu = menu(model: "sonnet", advisor: ModelMenu.Advisor(saved: .model("opus")))
        #expect(row("default", in: menu.partner)?.trail == "Opus")
        #expect(menu.tie == .live)
        #expect(menu.summary.text == "From your next prompt, Sonnet does the work and may ask Opus, as Claude Code's settings say, at Opus rates.")
    }

    @Test func followingClaudesSettingIsTheDefaultRowWhileTheAppDefaultFollowsItToo() {
        let menu = menu(advisor: ModelMenu.Advisor(override: AdvisorChoice.claudeSetting, saved: .none))
        #expect(menu.partner?.checked == 0)
        #expect(row(AdvisorChoice.claudeSetting, in: menu.partner) == nil)
    }

    @Test func aSetAppDefaultGivesClaudesSettingARowOfItsOwn() {
        let menu = menu(model: "sonnet",
                        advisor: ModelMenu.Advisor(appDefault: "opus", saved: .model("fable")))
        #expect(menu.partner?.rows.map(\.label) == ["Default", "Fable", "Opus", "Sonnet", "Off", "Claude Code's setting"])
        #expect(row("default", in: menu.partner)?.trail == "Opus")
        #expect(row("default", in: menu.partner)?.checked == true)
        #expect(row("opus", in: menu.partner)?.checked == false)
        #expect(row(AdvisorChoice.claudeSetting, in: menu.partner)?.trail == "Fable")
        #expect(menu.summary.text == "From your next prompt, Sonnet does the work and may ask Opus on a hard step. Each ask is billed at Opus rates.")
    }

    @Test func advisorsTheModelOutranksAreDimmedAndSayWhy() throws {
        let menu = menu(model: "opus")
        let sonnet = try #require(row("sonnet", in: menu.partner))
        #expect(sonnet.dimmed)
        #expect(sonnet.trail == nil)
        #expect(sonnet.caption == "Ranks below Opus")
        #expect(sonnet.hint.text == "Sonnet can't advise Opus, which outranks it. Pick a lighter model to use this one.")
        #expect(sonnet.help?.contains("at least as capable") == true)
        #expect(row("opus", in: menu.partner)?.dimmed == false)
        #expect(row("fable", in: menu.partner)?.dimmed == false)
    }

    @Test func everyRowCarriesAMarkAndAShortCaption() {
        let menu = menu(model: "sonnet")
        #expect(menu.lead.rows.map(\.icon) == ["slider.horizontal.3", "book", "music.note", "pencil.line", "leaf"])
        #expect(menu.lead.rows.map(\.caption) == [
            "Claude Code's own setting", "Writing and long-form prose", "Strongest reasoning, slowest",
            "Everyday speed and depth", "Fastest and cheapest",
        ])
        #expect(menu.partner?.rows.map(\.icon) == ["slider.horizontal.3", "book", "music.note", "pencil.line", "nosign"])
        #expect(menu.partner?.rows.map(\.caption) == [
            "Follows Claude Code", "The only advisor Fable takes", "Strongest second opinion",
            "A lighter second opinion", "No second model is asked",
        ])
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
        #expect(menu.lead.rows.first?.caption == "Fast.")
    }

    @Test func nothingIsDimmedUnderClaudesDefaultModel() {
        let menu = menu(model: nil)
        #expect(menu.partner?.rows.contains(where: \.dimmed) == false)
        #expect(menu.summary.text.hasPrefix("From your next prompt, Claude Code's default model does the work."))
    }

    @Test func anOutrankedPickStaysCheckedAndIsCalledUnused() throws {
        let menu = menu(model: "opus", advisor: ModelMenu.Advisor(override: "sonnet", saved: .none))
        let sonnet = try #require(row("sonnet", in: menu.partner))
        #expect(sonnet.checked)
        #expect(!sonnet.dimmed)
        #expect(sonnet.trail == "unused")
        #expect(menu.tie == .cut)
        #expect(menu.summary.text == "Sonnet can't advise Opus, which outranks it, so turns run without an advisor. Pick a stronger advisor or a lighter model.")
        #expect(menu.summary.spans.first?.tone == .warn)
    }

    @Test func anOutrankedDefaultKeepsItsNameAndSaysUnused() {
        let menu = menu(model: "opus", advisor: ModelMenu.Advisor(saved: .model("sonnet")))
        #expect(row("default", in: menu.partner)?.trail == "Sonnet · unused")
        #expect(menu.tie == .cut)
    }

    @Test func settingsThatSwitchTheAdvisorOffFlagTheColumn() {
        let menu = menu(model: "sonnet", advisor: ModelMenu.Advisor(override: "opus", saved: .disabled))
        #expect(menu.partner?.flag == "off in settings")
        #expect(row("opus", in: menu.partner)?.trail == "off")
        #expect(row("default", in: menu.partner)?.trail == "off")
        #expect(menu.tie == .cut)
        #expect(menu.summary.text == "Claude Code's settings switch the advisor off, so turns run without one. Take CLAUDE_CODE_DISABLE_ADVISOR_TOOL out of them to use one.")
        #expect(menu.summary.spans.contains { $0.tone == .code && $0.text == AdvisorChoice.disablingVariable })
    }

    @Test func offIsNotAProblemEvenWhenSettingsSwitchItOff() {
        let menu = menu(advisor: ModelMenu.Advisor(override: AdvisorChoice.off, saved: .disabled))
        #expect(menu.tie == .none)
        #expect(menu.summary.text == "From your next prompt, Opus does the work alone. No advisor is asked.")
    }

    @Test func anAdvisorRefusedEarlierIsMarkedAndCanBePickedAgain() throws {
        let menu = menu(model: "sonnet", advisor: ModelMenu.Advisor(saved: .none, refused: ["opus"]))
        let opus = try #require(row("opus", in: menu.partner))
        #expect(opus.trail == "refused")
        #expect(opus.warns)
        #expect(!opus.dimmed)
        #expect(opus.hint.text == "Claude Code refused this advisor earlier. Pick it to try again.")
    }

    @Test func aRefusedPickCutsTheWire() {
        let menu = menu(model: "sonnet", advisor: ModelMenu.Advisor(override: "opus", saved: .none,
                                                                    refusal: .advisor, refused: ["opus"]))
        #expect(row("opus", in: menu.partner)?.trail == "refused")
        #expect(menu.tie == .cut)
        #expect(menu.summary.text == "Claude Code refused Opus as an advisor, so turns run without it. Pick it again to try once more.")
    }

    @Test func anOldClaudeCodeSwapsTheAdvisorRowsForANote() {
        let menu = menu(advisor: ModelMenu.Advisor(override: "opus", tooOld: "The advisor needs a newer one."))
        #expect(menu.partner?.rows.isEmpty == true)
        #expect(menu.partner?.note == PairedMenu.Note(title: "Needs a newer Claude Code",
                                                      text: "The advisor needs a newer one."))
        #expect(menu.tie == .none)
        #expect(menu.lead.rows.count == 5)
        #expect(menu.summary.text == "From your next prompt, Opus does the work. This Claude Code is too old to take an advisor.")
    }

    @Test func aCustomAdvisorGetsOneCheckedRow() throws {
        let menu = menu(model: "sonnet", advisor: ModelMenu.Advisor(override: "claude-opus-5-5", saved: .none))
        let custom = try #require(row("claude-opus-5-5", in: menu.partner))
        #expect(custom.checked)
        #expect(menu.partner?.rows.count == 6)
        #expect(menu.tie == .live)
    }

    @Test func theCacheWarningShowsOnlyOnAnotherModelOnceThereAreTurns() {
        let fresh = menu()
        #expect(row("sonnet", in: fresh.lead)?.hint.text == "The everyday balance of speed and depth.")
        let used = menu(hasTurns: true)
        #expect(row("sonnet", in: used.lead)?.hint.text
                == "The everyday balance of speed and depth. A different model may not reuse the cached context.")
        #expect(row("opus", in: used.lead)?.hint.text == "The strongest reasoning, and the slowest.")
    }

    @Test func anAgentWithNoAdvisorGetsTheModelColumnAloneInItsOwnOrder() {
        let menu = menu(model: nil, agent: .codex, advisor: nil)
        #expect(menu.partner == nil)
        #expect(!menu.staysOpen)
        #expect(menu.lead.rows.map(\.label) == ModelChoice.options(for: .codex).map(\.title))
        #expect(menu.lead.checked == 0)
        #expect(menu.summary.text == "From your next prompt, Codex's default model does the work.")
    }

    @Test func picksReachTheSessionWithTheRowsOwnValue() {
        var models: [String?] = []
        var advisors: [String?] = []
        let menu = ModelMenu(agent: .claudeCode, options: ModelChoice.claude, model: "sonnet",
                             advisor: ModelMenu.Advisor(override: "opus", saved: .none))
            .menu(pickModel: { models.append($0) }, pickAdvisor: { advisors.append($0) })
        row("default", in: menu.lead)?.pick()
        row("haiku", in: menu.lead)?.pick()
        row("default", in: menu.partner)?.pick()
        row("fable", in: menu.partner)?.pick()
        row(AdvisorChoice.off, in: menu.partner)?.pick()
        #expect(models == [nil, "haiku"])
        #expect(advisors == [nil, "fable", "off"])
    }
}

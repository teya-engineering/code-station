import SwiftUI
import StationCore

// What the agent takes with it, as a checklist: where it looks, since when, which servers
// it can ask and which skills it loads. Every setting is on the card at rest with its
// state in words, so nothing about the run is behind a click.
struct TroubleshootKitCard: View {
    @Environment(SessionRunner.self) private var runner
    @Environment(SkillsManager.self) private var skills
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let session: ChatSession
    let reading: TroubleshootBriefReading
    let environments: [TroubleshootEnvironment]
    let sources: [TroubleshootSource]
    let hasManagedServers: Bool
    // The project the kit is kept for, when the session has one to name.
    let keptFor: String?
    @Binding var kit: TroubleshootKit
    let signIn: (TroubleshootSource) -> Void
    let manageServers: () -> Void
    let manageSkills: () -> Void
    let refocus: () -> Void

    @State private var editingTime = false
    @State private var showsEverySkill = false
    @FocusState private var timeFocused: Bool

    private static let timePresets = ["Last 30 minutes", "Last 2 hours", "Today"]
    // Enough rows to see what is picked and suggested without the card running off the
    // page. The rest wait behind one click.
    private static let skillRows = 5

    private var sessionID: UUID { session.id }
    private var brief: SessionComposerStore.TroubleshootBrief { runner.composer.brief(sessionID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Hairline()
            whereRow
            Hairline()
            whenRow
            Hairline()
            sourcesBlock
            Hairline()
            skillsBlock
        }
        .cardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Kit")
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
            Text("Kit").font(Typography.title)
            Text("What the agent takes with it")
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: Space.sm)
            if let keptFor {
                HStack(spacing: Space.xs) {
                    Image(systemName: "pin")
                    Text("Kept for \(keptFor)").lineLimit(1).truncationMode(.middle)
                }
                .font(Typography.caption)
                .foregroundStyle(.tertiary)
                .appTooltip("The kit you last used in \(keptFor) comes back next time")
            }
        }
        .padding(Space.card)
    }

    private func label(_ title: String, mark: CaseMark.State) -> some View {
        HStack(spacing: Space.md) {
            CaseMark(state: mark)
            Text(title).font(Typography.label)
        }
        .frame(width: CaseMetrics.kitLabel, alignment: .leading)
    }

    private func fromText(_ shown: Bool) -> some View {
        Text("from your text")
            .font(Typography.caption)
            .foregroundStyle(Theme.accent)
            .opacity(shown ? 1 : 0)
            .motion(Motion.reveal, value: shown)
            .accessibilityHidden(!shown)
    }

    // MARK: Where

    // The deployment only tells the agent where to look first. It never hides a server.
    private var whereRow: some View {
        let picked = reading.environment
        return HStack(alignment: .top, spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                label("Where", mark: picked == nil ? .open : .settled)
                fromText(reading.environmentFromText)
                    .padding(.leading, CaseMetrics.mark + Space.md)
            }
            FlowRow(spacing: Space.sm) {
                ChoicePill(title: "Any", selected: picked == nil, height: ControlHeight.sm) { setEnvironment(nil) }
                ForEach(environments) { environment in
                    ChoicePill(title: environment.title, selected: picked == environment,
                               dot: environment.isDangerous ? Theme.attention : nil,
                               height: ControlHeight.sm) { setEnvironment(environment) }
                }
            }
        }
        .padding(Space.card)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Where: \(picked?.title ?? "Any environment")")
    }

    private func setEnvironment(_ environment: TroubleshootEnvironment?) {
        runner.composer.editBrief(sessionID) {
            $0.environment = environment
            $0.environmentSetByHand = true
        }
        kit.environment = environment?.name
    }

    // MARK: When

    // A preset puts the person's words in the brief, so the agent reads "Last 2 hours"
    // the same way it reads a time typed by hand.
    private var whenRow: some View {
        HStack(spacing: Space.md) {
            label("When", mark: reading.timeWindow.isEmpty ? .open : .settled)
            Group {
                if editingTime {
                    TextField("Your own words: yesterday 09:00 to 09:30", text: Binding(
                        get: { brief.incidentTime },
                        set: { words in
                            runner.composer.editBrief(sessionID) {
                                $0.incidentTime = words
                                $0.timeSetByHand = true
                            }
                        }))
                        .textFieldStyle(.plain)
                        .font(Typography.detail)
                        .focused($timeFocused)
                        .onSubmit { editingTime = false }
                        .onExitCommand { editingTime = false }
                        .padding(.horizontal, Space.md)
                        .frame(height: ControlHeight.md)
                        .surface(Theme.field, cornerRadius: Radius.control, border: Theme.accent)
                        .accessibilityLabel("When did it happen?")
                        .accessibilityHint("Use your own words. No timezone is assumed.")
                        .transition(.fadeIn)
                        .onAppear { timeFocused = true }
                        .onChange(of: timeFocused) { _, focused in
                            if !focused { editingTime = false }
                        }
                } else {
                    HStack(spacing: Space.md) {
                        ActionButton(title: reading.timeWindow.isEmpty ? "Any time" : reading.timeWindow,
                                     tone: .outlined, height: ControlHeight.md, icon: "clock", disclosure: true)
                            .appMenu { timeMenu }
                            .accessibilityLabel(reading.timeWindow.isEmpty ? "When: any time" : "When: \(reading.timeWindow)")
                        fromText(reading.timeFromText)
                    }
                    .transition(.fadeIn)
                }
            }
            .motion(Motion.reveal, value: editingTime)
            Spacer(minLength: 0)
        }
        .padding(Space.card)
    }

    private var timeMenu: [MenuEntry] {
        let current = reading.timeWindow
        let found = TroubleshootRecognised.timeWindow(in: brief.problem)
        var entries: [MenuEntry] = []
        if let found {
            entries.append(.item(found, checked: reading.timeFromText, subtitle: "From your text") {
                runner.composer.editBrief(sessionID) { $0.timeSetByHand = false }
                refocus()
            })
            entries.append(.separator)
        }
        entries += Self.timePresets.map { preset in
            .item(preset, checked: !reading.timeFromText && current == preset) { setTime(preset) }
        }
        entries.append(.item("Any time", checked: current.isEmpty) { setTime("") })
        if !current.isEmpty, !reading.timeFromText, !Self.timePresets.contains(current) {
            entries.append(.item(current, checked: true, subtitle: "In your own words") {})
        }
        entries.append(.separator)
        entries.append(.item("Your own words…", icon: "pencil") {
            runner.composer.editBrief(sessionID) {
                if !$0.timeSetByHand { $0.incidentTime = current }
                $0.timeSetByHand = true
            }
            editingTime = true
        })
        return entries
    }

    private func setTime(_ window: String) {
        runner.composer.editBrief(sessionID) {
            $0.incidentTime = window
            $0.timeSetByHand = true
        }
        refocus()
    }

    // MARK: Sources

    private var sourcesBlock: some View {
        let enabled = brief.mcpServersEnabled
        let off = Set(kit.leftOutServers)
        let taken = sources.filter { !off.contains($0.name) }
        let leftOut = sources.count - taken.count
        let ready = taken.filter(\.answers).count
        let checking = taken.contains { $0.state == .checking }
        let mark: CaseMark.State = !enabled || (hasManagedServers && taken.isEmpty) ? .off
            : taken.contains { !$0.goes } ? .attention
            : checking ? .checking : .settled
        let summary = !enabled ? "Not used"
            : !hasManagedServers ? "\(session.agent.title)’s own"
            : taken.isEmpty ? "All left out"
            : "\(ready) of \(taken.count) ready" + (leftOut > 0 ? ", \(leftOut) left out" : "")
        return VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.md) {
                label("Sources", mark: mark)
                Text(summary)
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .motion(Motion.control, value: summary)
                Spacer(minLength: Space.sm)
                InlineLink(title: "Manage servers…", action: manageServers)
                Toggle(isOn: Binding(
                    get: { brief.mcpServersEnabled },
                    set: { on in
                        runner.composer.editBrief(sessionID) { $0.mcpServersEnabled = on }
                        kit.mcpServersEnabled = on
                    })) { EmptyView() }
                    .toggleStyle(.appSwitch)
                    .appTooltip("Use MCP servers")
                    .accessibilityLabel("Use MCP servers")
            }
            if !hasManagedServers {
                Text(enabled ? "Any server \(session.agent.title) already has goes along."
                             : "The agent works from what is pasted here.")
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: Space.xxs) {
                    ForEach(sources) { source in
                        sourceRow(source, enabled: enabled, leftOut: off.contains(source.name))
                    }
                }
                .opacity(enabled ? 1 : 0.55)
                .motion(Motion.control, value: enabled)
            }
        }
        .padding(Space.card)
    }

    // Ticked servers go along. Unticking one leaves it out of this case and the next ones
    // for the project, whatever state it is in.
    private func sourceRow(_ source: TroubleshootSource, enabled: Bool, leftOut: Bool) -> some View {
        let word = !enabled ? "Not used" : leftOut ? "Left out" : source.word(for: session.agent)
        let wantsLook = enabled && !leftOut && !source.goes
        return HStack(spacing: Space.md) {
            Toggle(isOn: Binding(
                get: { !leftOut },
                set: { on in
                    var off = Set(kit.leftOutServers)
                    if on { off.remove(source.name) } else { off.insert(source.name) }
                    kit.leftOutServers = off.sorted()
                })) {
                Text(source.name)
                    .font(Typography.data)
                    .foregroundStyle(leftOut ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .toggleStyle(.appCheckbox)
            .disabled(!enabled)
            Spacer(minLength: Space.sm)
            Text(word)
                .font(Typography.caption)
                .foregroundStyle(wantsLook ? AnyShapeStyle(Theme.attentionText) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .fixedSize()
                .contentTransition(.opacity)
            if enabled, !leftOut, source.canSignIn {
                ActionButton(title: "Sign in", tone: .attentionOutlined, height: ControlHeight.sm) { signIn(source) }
                    .accessibilityLabel("Sign in to \(source.name)")
                    .transition(.fadeIn)
            }
        }
        .frame(minHeight: ControlHeight.sm)
        .motion(Motion.control, value: word)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(source.name), \(word)")
    }

    // MARK: Skills

    private struct SkillRow: Identifiable {
        let name: String
        let description: String?
        let installed: Bool
        let reason: String?
        var id: String { name }
    }

    // Picked skills lead, then the ones the brief points at, then the rest. A skill that
    // was picked but is not installed for this agent stays in the list, so it is seen to
    // be left out rather than silently dropped.
    private var skillRows: [SkillRow] {
        let available = TroubleshootSkills.available(skills, for: session.agent)
        let sourceNames = sources.map(\.name)
        var rows = available.map { plugin in
            SkillRow(name: plugin.name, description: plugin.description.nilIfBlank, installed: true,
                     reason: TroubleshootSkillHint.reason(for: plugin.name, description: plugin.description,
                                                         problem: brief.problem, sources: sourceNames))
        }
        let known = Set(available.map(\.name))
        rows += kit.skills.filter { !known.contains($0) }.sorted().map {
            SkillRow(name: $0, description: nil, installed: false, reason: nil)
        }
        func rank(_ row: SkillRow) -> Int {
            kit.skills.contains(row.name) ? 0 : row.reason != nil ? 1 : 2
        }
        return rows.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    private var skillsBlock: some View {
        let rows = skillRows
        let chosen = rows.filter { $0.installed && kit.skills.contains($0.name) }.count
        let shown = showsEverySkill ? rows : Array(rows.prefix(Self.skillRows))
        let summary = !skills.hasLoaded ? "Reading…"
            : chosen == 0 ? "None load" : "\(chosen) \(chosen == 1 ? "loads" : "load") at the start"
        return VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.md) {
                label("Skills", mark: !skills.hasLoaded ? .checking : chosen > 0 ? .settled : .open)
                Text(summary)
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .motion(Motion.control, value: summary)
                Spacer(minLength: Space.sm)
                InlineLink(title: "Manage skills…", action: manageSkills)
            }
            if rows.isEmpty, skills.hasLoaded {
                Text("No skills are installed for \(session.agent.title). The agent uses what it already knows.")
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(shown) { row in
                        skillRow(row).transition(.fadeIn)
                    }
                    if rows.count > Self.skillRows {
                        InlineLink(title: showsEverySkill ? "Show fewer" : "Show \(rows.count - Self.skillRows) more") {
                            showsEverySkill.toggle()
                        }
                        .padding(.leading, CaseMetrics.mark + Space.md)
                    }
                }
                .motion(Motion.reveal, value: showsEverySkill)
            }
        }
        .padding(Space.card)
    }

    private func skillRow(_ row: SkillRow) -> some View {
        HStack(spacing: Space.md) {
            Toggle(isOn: Binding(
                get: { row.installed && kit.skills.contains(row.name) },
                set: { on in
                    var picked = Set(kit.skills)
                    if on { picked.insert(row.name) } else { picked.remove(row.name) }
                    kit.skills = picked.sorted()
                })) {
                Text(row.name)
                    .font(Typography.data)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .toggleStyle(.appCheckbox)
            .disabled(!row.installed)
            .appTooltip(row.description ?? "")
            Spacer(minLength: Space.sm)
            if !row.installed {
                Text("Not installed for \(session.agent.title)")
                    .font(Typography.caption)
                    .foregroundStyle(Theme.attentionText)
                    .lineLimit(1)
            } else if let reason = row.reason {
                Text(reason)
                    .font(Typography.caption)
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
                    .padding(.horizontal, Space.sm)
                    .frame(height: ControlHeight.xs)
                    .washSurface(tint: Theme.accent, cornerRadius: Radius.tag)
                    .transition(.fadeIn)
            }
        }
        .frame(minHeight: ControlHeight.sm)
        .accessibilityElement(children: .combine)
        .accessibilityHint(row.installed ? row.reason ?? "" : "Not installed for \(session.agent.title), so it is left out")
    }
}

// The kit a diagnosis went with, read back once it runs. Nothing here can be changed: a
// kit is set before the start, and what the agent has now is what it was sent with.
struct TroubleshootSentKit: View {
    let session: ChatSession
    let sent: TroubleshootSentBrief?
    // How each server the agent was sent with stands now, since a sign-in can lapse
    // while a diagnosis runs.
    let sources: [TroubleshootSource]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            row("Where", session.troubleshootEnvironment.map(environmentTitle) ?? "Any environment")
            row("When", session.troubleshootTimeWindow ?? "Any time")
            if let sent {
                Hairline()
                VStack(alignment: .leading, spacing: Space.sm) {
                    caps("Sources", sent.mcpServersEnabled ? counted(sent.sources.count, "server") : "Not used")
                    ForEach(sent.sources, id: \.self) { name in
                        let now = sources.first { $0.name == name }
                        KitStatusRow(name: name, word: now?.word(for: session.agent) ?? "Went along",
                                     state: now.map { $0.goes ? .settled : .attention } ?? .settled)
                    }
                    ForEach(sent.sourcesLeftBehind, id: \.self) { name in
                        KitStatusRow(name: name, word: "Left behind", state: .off)
                    }
                    ForEach(sent.sourcesLeftOut ?? [], id: \.self) { name in
                        KitStatusRow(name: name, word: "Left out", state: .off)
                    }
                }
                Hairline()
                VStack(alignment: .leading, spacing: Space.sm) {
                    caps("Skills", sent.skills.isEmpty ? "None named" : "\(sent.skills.count) named in the brief")
                    ForEach(sent.skills, id: \.self) { name in
                        KitStatusRow(name: name, word: "Named in the brief", state: .settled)
                    }
                }
            }
        }
    }

    private func environmentTitle(_ name: String) -> String {
        TroubleshootEnvironment.all.first { $0.name == name }?.title ?? name
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(spacing: Space.md) {
            Text(title)
                .font(Typography.label)
                .frame(width: CaseMetrics.kitLabel, alignment: .leading)
            Text(value)
                .font(Typography.detail)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func caps(_ title: String, _ summary: String) -> some View {
        HStack(spacing: Space.md) {
            Text(title).font(Typography.label)
            Text(summary)
                .font(Typography.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }
}

import SwiftUI
import StationCore

// What one agent's cell shows for one package. A cell holds a single control, so the
// state picks the control.
enum SkillCell: Equatable {
    // The agent is not on this Mac, so there is nothing to offer.
    case missing
    case install
    // The version is nil when the agent does not report one.
    case installed(version: String?)
    case disabled
    case updateDue(installed: String, latest: String)
    case working(String)

    var isWorking: Bool {
        if case .working = self { return true }
        return false
    }

    static func resolve(installation: SkillInstallation?, latestVersion: String?,
                        progress: SkillActionProgress?, available: Bool) -> SkillCell {
        let outdated = SkillsManager.isOutdated(installedVersion: installation?.version,
                                                latestVersion: latestVersion)
        if let progress {
            // The steps before and after the real work, such as checking the marketplace,
            // are shared by every action. The cell names the action they belong to, which
            // is read from what the cell offered before the click.
            switch progress {
            case .installing: return .working("Installing…")
            case .updating: return .working("Updating…")
            case .uninstalling: return .working("Removing…")
            case .checkingMarketplace, .addingMarketplace, .refreshingMarketplace, .checkingInstallation:
                return .working(installation == nil ? "Installing…" : outdated ? "Updating…" : "Removing…")
            }
        }
        guard let installation else { return available ? .install : .missing }
        if outdated, let latestVersion {
            return .updateDue(installed: installation.version, latest: latestVersion)
        }
        if !installation.enabled { return .disabled }
        return .installed(version: installation.version == "unknown" ? nil : installation.version)
    }
}

// An agent's name over its column. An agent that is missing or could not be read says so
// beside its name when there is room, and always in its tooltip and spoken label.
struct SkillHostHeading: View {
    let host: SkillHost
    let found: Bool
    let failure: String?
    // On the Tools page the name is written plainly beside a dot in the agent's own colour.
    var titled = false

    private var note: String? {
        if !found { return "not found" }
        return failure == nil ? nil : "error"
    }

    private var reason: String? {
        if !found { return "\(host.title) was not found on this Mac" }
        return failure.map { "\(host.title) plugin status could not be read. \($0)" }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            label(note: note)
            label(note: nil)
        }
        .padding(.leading, Space.md)
        .frame(width: SkillsMetrics.hostColumnWidth, alignment: .leading)
        .opacity(found ? 1 : 0.7)
        .contentShape(Rectangle())
        .appTooltip(reason)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(note.map { "\(host.title) \($0)" } ?? host.title)
        .accessibilityAddTraits(.isHeader)
    }

    private func label(note: String?) -> some View {
        HStack(spacing: Space.xs) {
            Circle()
                .fill(failure != nil ? Theme.deletion : !found ? Theme.dotOff : titled ? host.tint : Theme.dotOn)
                .frame(width: Space.sm, height: Space.sm)
            if titled {
                Text(host.title).font(Typography.caption)
            } else {
                Text(host.title)
                    .capsText()
                    .textCase(.uppercase)
            }
            if let note {
                Text(note).font(Typography.micro.weight(.medium))
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

// The packages of one marketplace: its name once, then one card with a row for each.
struct SkillGroup: View {
    let manager: SkillsManager
    let source: SkillMarketplaceConfiguration
    let plugins: [SkillMarketplace.Plugin]
    // On the Tools page each marketplace is a card that carries its own heading, with the
    // agents named over their columns. The sheet keeps one pinned row of headings instead.
    var headed = false
    let uninstall: (SkillMarketplace.Plugin, SkillHost) -> Void

    var body: some View {
        if headed { card } else { plain }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.md) {
                HStack(spacing: Space.sm) {
                    Text(source.label)
                        .font(Typography.title)
                        .lineLimit(1)
                    CountBadge(count: plugins.count)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                ForEach(SkillHost.allCases) { host in
                    SkillHostHeading(host: host,
                                     found: manager.isAvailable(host),
                                     failure: manager.hostFailure(host),
                                     titled: true)
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, Space.card)
            .padding(.vertical, Space.lg)
            .background(Theme.sunken)
            .overlay(alignment: .bottom) { Hairline() }
            rows
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.card))
        .cardSurface()
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(Array(plugins.enumerated()), id: \.element.id) { index, plugin in
                SkillRow(manager: manager, plugin: plugin, page: headed, uninstall: { uninstall(plugin, $0) })
                    // Drawn over the row, so every row stands the same height.
                    .overlay(alignment: .top) {
                        if index > 0 { Hairline() }
                    }
            }
        }
    }

    private var plain: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                Text(source.label)
                    .font(Typography.data)
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
                Text(plugins.count == 1 ? "1 package" : "\(plugins.count) packages")
                    .font(Font.mono(Typography.Size.micro))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .padding(.horizontal, Space.card)
            .padding(.top, Space.md)
            .padding(.bottom, Space.sm)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            rows
            // The rows fill under the pointer edge to edge, so the card cuts their corners.
            .clipShape(RoundedRectangle(cornerRadius: Radius.card))
            .cardSurface()
        }
    }
}

private struct SkillRow: View {
    let manager: SkillsManager
    let plugin: SkillMarketplace.Plugin
    // The Tools page leads each row with the package's tile and leaves the version to the
    // cells, which already show the one each agent has.
    var page = false
    let uninstall: (SkillHost) -> Void

    @State private var hovering = false

    var body: some View {
        let outdated = SkillHost.allCases.contains { manager.isOutdated(plugin, on: $0) }
        let failures = SkillHost.allCases.compactMap { host in
            manager.actionFailure(plugin, on: host).map { "\(host.title): \($0)" }
        }

        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.md) {
                Group {
                    if page { pagePackage } else { package }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, Space.xs)
                ForEach(SkillHost.allCases) { host in
                    SkillHostCell(manager: manager, plugin: plugin, host: host,
                                  rowHovering: hovering, page: page) { uninstall(host) }
                }
            }
            if !failures.isEmpty {
                Text(failures.joined(separator: "\n"))
                    .font(Typography.caption)
                    .foregroundStyle(Theme.deletion)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Space.card)
        .padding(.vertical, Space.md)
        .frame(minHeight: SkillsMetrics.rowHeight)
        .overlay(alignment: .leading) {
            if outdated {
                Rectangle().fill(Theme.secret).frame(width: Space.xxs)
                    .transition(.fadeIn)
            }
        }
        .contentShape(Rectangle())
        .hoverFill(cornerRadius: 0)
        .onPointerHover { hovering = $0 }
        .motion(Motion.control, value: outdated)
    }

    private var pagePackage: some View {
        HStack(spacing: Space.lg) {
            SkillPackageTile(plugin: plugin)
            VStack(alignment: .leading, spacing: Space.xxs) {
                CutLine(plugin.name)
                    .scaledText(Typography.Size.body, .semibold)
                if !plugin.description.isBlank {
                    CutLine(plugin.description)
                        .scaledText(Typography.Size.detail)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .appTooltip(pageTooltip)
    }

    // The version and category leave the row on the page, so they are kept one hover away.
    private var pageTooltip: String? {
        let parts = [plugin.version.map { "Version \($0)" }, plugin.category?.capitalized].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var package: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                CutLine(plugin.name)
                    .scaledText(Typography.Size.body, .semibold)
                if let version = plugin.version {
                    Text(version)
                        .font(Font.mono(Typography.Size.micro))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                if let category = plugin.category {
                    Text(category)
                        .capsText()
                        .textCase(.uppercase)
                        .foregroundStyle(Theme.accent)
                        .fixedSize()
                }
            }
            if !plugin.description.isBlank {
                CutLine(plugin.description)
                    .scaledText(Typography.Size.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct SkillHostCell: View {
    let manager: SkillsManager
    let plugin: SkillMarketplace.Plugin
    let host: SkillHost
    let rowHovering: Bool
    var page = false
    let uninstall: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @FocusState private var removeFocused: Bool

    var body: some View {
        let progress = manager.progress(of: plugin, on: host)
        let state = SkillCell.resolve(installation: manager.installation(of: plugin, on: host),
                                      latestVersion: plugin.version,
                                      progress: progress,
                                      available: manager.isAvailable(host))
        let locked = !manager.canManage(host) || manager.isUpdatingAll || manager.isRefreshing

        Group {
            switch state {
            case .missing:
                Hairline(Theme.dotOff)
                    .frame(width: Space.lg)
                    .padding(.leading, Space.md)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .appTooltip("\(host.title) was not found on this Mac")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(host.title) not found")
            case .install:
                ActionButton(title: "Install", tone: .quiet(outlined: rowHovering),
                             height: ControlHeight.sm, size: Typography.Size.caption, icon: "plus") {
                    Task { await manager.setInstalled(true, plugin: plugin, on: host) }
                }
                .motion(Motion.hover, value: rowHovering)
                .disabled(locked)
                .accessibilityLabel("Install \(plugin.name) in \(host.title)")
                .transition(.fadeIn)
            case .installed(let version):
                installed(version: version, enabled: true, locked: locked)
            case .disabled:
                installed(version: nil, enabled: false, locked: locked)
            case .updateDue(let installed, let latest) where page:
                ActionButton(title: "Update", tone: .attention, height: ControlHeight.sm,
                             size: Typography.Size.caption, icon: "arrow.down.to.line") {
                    Task { await manager.update(plugin, on: host) }
                }
                .appTooltip(installed == "unknown" ? "Update to \(latest)" : "\(installed) installed, \(latest) is out")
                .disabled(locked)
                .accessibilityLabel("Update \(plugin.name) in \(host.title) to \(latest)")
                .transition(.land(reduceMotion: reduceMotion))
            case .updateDue(let installed, let latest):
                SkillUpdateDue(installed: installed, latest: latest) {
                    Task { await manager.update(plugin, on: host) }
                }
                .disabled(locked)
                .accessibilityLabel("Update \(plugin.name) in \(host.title) to \(latest)")
                .transition(.fadeIn)
            case .working(let action):
                HStack(spacing: Space.sm) {
                    LoopSpinner()
                    Text(action)
                        .font(Typography.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.horizontal, Space.md)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .appTooltip(progress?.rawValue)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(action) \(plugin.name) in \(host.title)")
                .transition(.fadeIn)
            }
        }
        .frame(width: SkillsMetrics.hostColumnWidth, height: ControlHeight.md, alignment: .leading)
        // Keyed on the work alone, so a cell lands when its own action ends and stays
        // still when a refresh in the background changes what it shows.
        .motion(Motion.pop, value: state.isWorking)
    }

    private func installed(version: String?, enabled: Bool, locked: Bool) -> some View {
        let shown = hovering || removeFocused
        return HStack(spacing: Space.xs) {
            if enabled {
                Image(systemName: "checkmark")
                    .font(page ? Typography.caption.weight(.semibold) : Typography.micro)
                    .foregroundStyle(page ? Theme.accent : Theme.dotOn)
                    .accessibilityHidden(true)
            }
            Group {
                if let version, enabled, page {
                    CutLine(version)
                        .font(Typography.caption.weight(.medium))
                        .foregroundStyle(Theme.accent)
                        .contentTransition(.numericText())
                } else if let version, enabled {
                    CutLine(version).font(Font.mono(Typography.Size.micro))
                } else {
                    Text(enabled ? "Installed" : "Disabled")
                        .font(Typography.caption.weight(.medium))
                        .foregroundStyle(enabled ? Color.primary : Color.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(enabled ? "Installed \(version ?? "")" : "Disabled")

            Button(action: uninstall) {
                Image(systemName: "minus.circle")
                    .font(Typography.detail)
                    .foregroundStyle(Theme.deletion)
                    .frame(width: ControlHeight.xs, height: ControlHeight.xs)
                    .contentShape(Rectangle())
                    // The lift sits on the glyph, since the button carries a tooltip
                    // that AppKit cannot lay out under a scale.
                    .hoverLift(amount: Motion.smallLift)
            }
            .buttonStyle(.plain)
            .disabled(locked)
            .focused($removeFocused)
            .overlay(FocusRingStroke(focused: removeFocused))
            .accessibilityLabel("Uninstall \(plugin.name) from \(host.title)")
            .appTooltip("Uninstall from \(host.title)")
            .opacity(shown ? 1 : 0)
            .motion(Motion.hover, value: shown)
        }
        .padding(.leading, Space.md)
        .padding(.trailing, Space.xs)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(page ? Color.clear : Theme.field, in: RoundedRectangle(cornerRadius: Radius.control))
        .onPointerHover { hovering = $0 }
        .transition(.land(reduceMotion: reduceMotion))
    }
}

// An installed copy with a newer version on offer: the version in use on the attention
// wash, and the button that brings it up to date.
struct SkillUpdateDue: View {
    let installed: String
    let latest: String
    let update: () -> Void

    var body: some View {
        // The gaps are the smallest steps, so a six-figure version such as 1.10.0 and the
        // button both fit the column uncut.
        HStack(spacing: Space.xxs) {
            CutLine(installed == "unknown" ? "Installed" : installed)
                .font(Font.mono(Typography.Size.micro))
                .foregroundStyle(Theme.attentionText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Installed \(installed)")
            ActionButton(title: "Update", tone: .attention, height: ControlHeight.xs,
                         size: Typography.Size.caption, action: update)
                .appTooltip("Update to \(latest)")
        }
        .padding(.leading, Space.xs)
        .padding(.trailing, Space.xxs)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .surface(Theme.attentionWash, cornerRadius: Radius.control, border: Theme.attentionEdge)
    }
}

// A package's mark on the Tools page: a symbol picked from what the package is about, on a
// faint wash of a colour that stays the same for that package wherever it is listed.
private struct SkillPackageTile: View {
    let plugin: SkillMarketplace.Plugin

    var body: some View {
        let tint = Self.tint(for: plugin.name)
        Image(systemName: Self.symbol(for: plugin))
            .font(Typography.body.weight(.medium))
            .foregroundStyle(tint)
            .frame(width: ControlHeight.lg, height: ControlHeight.lg)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.control))
            .overlay(RoundedRectangle(cornerRadius: Radius.control).stroke(tint.opacity(0.22)))
            .accessibilityHidden(true)
    }

    static func symbol(for plugin: SkillMarketplace.Plugin) -> String {
        let name = plugin.name.lowercased()
        let bySubject: [(String, String)] = [
            ("grafana", "chart.bar.xaxis"), ("openapi", "doc.text"), ("api", "doc.text"),
            ("documentation", "doc.text.magnifyingglass"), ("flink", "waveform.path.ecg"),
            ("stream", "waveform.path.ecg"), ("catalog", "square.stack.3d.up"),
            ("data", "square.stack.3d.up"), ("dbt", "square.stack.3d.up"), ("druid", "square.stack.3d.up"),
            ("review", "arrow.triangle.branch"), ("proposal", "checkmark.shield"),
            ("incident", "exclamationmark.shield"), ("infra", "server.rack"),
            ("hazelcast", "memorychip"), ("postgres", "cylinder.split.1x2"),
            ("design", "paintpalette"), ("backend", "terminal"), ("kotlin", "terminal"), ("java", "terminal")
        ]
        if let match = bySubject.first(where: { name.contains($0.0) }) { return match.1 }
        switch plugin.category?.lowercased() {
        case "development": return "hammer"
        case "productivity": return "checklist"
        default: return "puzzlepiece.extension"
        }
    }

    // Summed rather than hashed, since Swift seeds its hashes afresh on every launch.
    static func tint(for name: String) -> Color {
        let palette = Theme.chartSeries
        let sum = name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[sum % palette.count]
    }
}

extension SkillHost {
    // The agent's own colour, the one its tile wears wherever it speaks.
    var tint: Color {
        switch self {
        case .claude: Theme.agentClaudeCode
        case .codex: Theme.agentCodex
        case .copilot: Theme.agentCopilot
        case .kiro: Theme.agentKiro
        case .opencode: Theme.agentOpenCode
        }
    }
}

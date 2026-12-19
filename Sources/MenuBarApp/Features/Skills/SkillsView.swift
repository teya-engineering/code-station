import SwiftUI
import StationCore

enum RepertoireFilter: CaseIterable, Identifiable {
    case all
    case installed
    case outdated

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All"
        case .installed: "Installed"
        case .outdated: "Updates"
        }
    }
    func matches(_ plugin: SkillMarketplace.Plugin, query: String, source: String?, installed: Bool, outdated: Bool) -> Bool {
        guard source == nil || plugin.marketplace == source else { return false }
        guard self != .installed || installed, self != .outdated || outdated else { return false }
        let term = query.trimmed
        return term.isEmpty || [plugin.name, plugin.description, plugin.marketplace, plugin.category ?? ""]
            .contains { $0.localizedCaseInsensitiveContains(term) }
    }

}

struct SkillsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DialogPresenter.self) private var dialogs
    @State private var manager: SkillsManager
    @State private var query = ""
    @State private var filter = RepertoireFilter.all
    @State private var showingMarketplaces = false
    @State private var sourceFilter: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(manager: SkillsManager) {
        _manager = State(initialValue: manager)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if showingMarketplaces {
                MarketplaceManagementView(manager: manager, add: addMarketplace) { source in
                    sourceFilter = source.marketplace
                    query = ""
                    filter = .all
                    showingMarketplaces = false
                }
                .transition(.headerPage(reduceMotion: reduceMotion))
            } else {
                content
                    .transition(.headerPage(reduceMotion: reduceMotion))
            }
            SheetFooter(dismiss: { dismiss() }) {
                Text("Installs apply to your user account across projects. Agents are managed separately.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: min(SkillsMetrics.sheetWidth,
                          (NSScreen.main?.visibleFrame.width ?? 1200) - SkillsMetrics.screenMargin),
               height: min(SkillsMetrics.sheetHeight,
                           (NSScreen.main?.visibleFrame.height ?? 860) - SkillsMetrics.screenMargin))
        .background(Theme.background)
        .motion(Motion.reveal, value: showingMarketplaces)
        .task { await manager.refresh() }
        .onChange(of: manager.marketplaceConfigurations) { _, sources in
            if let sourceFilter, !sources.contains(where: { $0.marketplace == sourceFilter }) {
                self.sourceFilter = nil
            }
        }
    }

    private var header: some View {
        HStack(spacing: Space.lg) {
            Text("Repertoire")
                .scaledSerif(Typography.Size.display)
                .fixedSize()
                .padding(.trailing, Space.md)
            ChoicePill(title: "Skills", selected: !showingMarketplaces,
                       count: manager.plugins.count, height: ControlHeight.md) {
                showingMarketplaces = false
            }
            ChoicePill(title: "Marketplaces", selected: showingMarketplaces,
                       count: manager.marketplaceConfigurations.count, height: ControlHeight.md) {
                showingMarketplaces = true
            }
            Spacer(minLength: Space.lg)
            if manager.isConfigured {
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    Text(refreshStatus).font(Typography.data).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if showingMarketplaces {
                ActionButton(title: "Add marketplace", tone: .dark, height: ControlHeight.md,
                             icon: "plus", action: addMarketplace)
                    .disabled(manager.isBusy)
                    .transition(.fadeIn)
            }
            if manager.isConfigured {
                ActionButton(title: manager.isRefreshing ? "Refreshing…" : "Refresh",
                             tone: .sunken,
                             height: ControlHeight.md,
                             icon: "arrow.clockwise") {
                    Task { await manager.refresh() }
                }
                .contentTransition(.interpolate)
                .motion(Motion.reveal, value: manager.isRefreshing)
                .disabled(manager.isBusy)
                .appTooltip("Refresh all marketplaces and installed versions")
            }
        }
        .padding(.horizontal, Space.pane)
        .headerBand(Theme.background)
    }

    @ViewBuilder private var content: some View {
        if (!manager.hasLoaded || manager.isRefreshing) && manager.plugins.isEmpty {
            PaneMessage(icon: "shippingbox",
                        title: "Fetching repertoire",
                        detail: "Reading the marketplace and each agent's installations.")
        } else if manager.plugins.isEmpty {
            marketplaceSetup
        } else {
            let groups = packageGroups
            VStack(spacing: 0) {
                if let notice = manager.catalogueNotice {
                    WarningStrip(notice)
                }
                ForEach(SkillHost.allCases) { host in
                    if let failure = manager.hostFailure(host) {
                        WarningStrip("\(host.title) plugin status could not be read. \(failure)")
                    }
                }
                filterBar
                if groups.isEmpty {
                    PaneMessage(icon: "line.3.horizontal.decrease.circle",
                                title: "No matching packages",
                                detail: "Try another search or filter.") {
                        ActionButton(title: "Clear filters", tone: .outlined) {
                            query = ""
                            filter = .all
                            sourceFilter = nil
                        }
                    }
                } else {
                    ScrollView {
                        // The headings are pinned inside the scroll view, so they keep
                        // the width of the rows when the scroll bar takes room of its own.
                        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                            Section {
                                ForEach(groups, id: \.source.marketplace) { group in
                                    SkillGroup(manager: manager, source: group.source, plugins: group.plugins) { plugin, host in
                                        dialogs.show(uninstallDialog(manager: manager, plugin: plugin, host: host))
                                    }
                                }
                            } header: {
                                columnHeadings
                            }
                        }
                        .padding(.horizontal, Space.pane)
                        .padding(.bottom, Space.pane)
                    }
                }
            }
        }
    }

    private var marketplaceSetup: some View {
        PaneMessage(icon: "shippingbox", title: manager.isConfigured ? "No packages available" : "Your repertoire starts here",
                    detail: manager.catalogueNotice ?? "Add a marketplace to browse and install skill packages.") {
            ActionButton(title: "Add marketplace", tone: .dark, action: addMarketplace)
        }
    }

    private func addMarketplace() {
        dialogs.show(Dialog(title: "Add marketplace",
                            message: "Connect a source, then choose which packages to install.",
                            content: AnyView(AddMarketplaceView(manager: manager)),
                            actions: [.init(label: "Cancel", kind: .cancel)], width: 620, isModal: true))
    }

    private var filterBar: some View {
        let updatesDue = manager.updateCount > 0
        return HStack(spacing: Space.md) {
            HStack(spacing: Space.sm) {
                Image(systemName: "magnifyingglass")
                    .font(Typography.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField("Filter packages", text: $query)
                    .textFieldStyle(.plain)
                    .font(Typography.detail)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(Typography.caption)
                            .foregroundStyle(.secondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hoverLift(amount: Motion.smallLift)
                    .accessibilityLabel("Clear filter")
                    .appTooltip("Clear filter")
                }
            }
            .padding(.horizontal, Space.md)
            .frame(width: SkillsMetrics.searchWidth, height: ControlHeight.md)
            .fieldSurface()

            ForEach(RepertoireFilter.allCases) { option in
                let count = filterCount(option)
                ChoicePill(title: option.title, selected: filter == option, count: count,
                           height: ControlHeight.md,
                           attention: option == .outdated && count > 0) {
                    filter = option
                }
            }
            if updatesDue {
                ActionButton(title: manager.isUpdatingAll ? "Updating…" : "Update all",
                             tone: .attention, height: ControlHeight.md) {
                    Task { await manager.updateAll() }
                }
                .contentTransition(.interpolate)
                .motion(Motion.reveal, value: manager.isUpdatingAll)
                .disabled(manager.isBusy)
                .transition(.fadeIn)
            }

            Spacer(minLength: Space.lg)
            OptionMenu(value: manager.marketplaceConfigurations.first { $0.marketplace == sourceFilter }?.label ?? "All marketplaces",
                       height: ControlHeight.md) {
                [.item("All marketplaces", checked: sourceFilter == nil) { sourceFilter = nil }]
                + manager.marketplaceConfigurations.map { source in
                    .item(source.label, checked: sourceFilter == source.marketplace) { sourceFilter = source.marketplace }
                }
            }
            .frame(width: SkillsMetrics.sourceMenuWidth)
        }
        .padding(.horizontal, Space.pane)
        .padding(.vertical, Space.lg)
        .motion(updatesDue ? Motion.reveal : Motion.leave, value: updatesDue)
    }

    // Laid out like a package row, so each agent's name stands over its own cells.
    private var columnHeadings: some View {
        HStack(spacing: Space.md) {
            Text("Package")
                .capsText()
                .textCase(.uppercase)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(SkillHost.allCases) { host in
                SkillHostHeading(host: host,
                                 found: manager.isAvailable(host),
                                 failure: manager.hostFailure(host))
            }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, Space.card)
        .padding(.bottom, Space.sm)
        .background(Theme.background)
    }

    // One group for each marketplace, in the order the marketplaces were added.
    private var packageGroups: [(source: SkillMarketplaceConfiguration, plugins: [SkillMarketplace.Plugin])] {
        let shown = manager.plugins.filter { plugin in
            filter.matches(plugin, query: query, source: sourceFilter,
                           installed: SkillHost.allCases.contains { manager.installation(of: plugin, on: $0) != nil },
                           outdated: SkillHost.allCases.contains { manager.isOutdated(plugin, on: $0) })
        }
        return manager.marketplaceConfigurations.compactMap { source in
            let plugins = shown.filter { $0.marketplace == source.marketplace }
            return plugins.isEmpty ? nil : (source, plugins)
        }
    }

    private func filterCount(_ option: RepertoireFilter) -> Int {
        switch option {
        case .all: manager.plugins.count
        case .installed: manager.installedPluginCount
        case .outdated: manager.plugins.count { plugin in
            SkillHost.allCases.contains { manager.isOutdated(plugin, on: $0) }
        }
        }
    }

    private var refreshStatus: String {
        guard let lastRefresh = manager.lastRefresh else { return "not yet refreshed" }
        let age = RelativeTime.short(lastRefresh)
        return age == "now" ? "refreshed now" : "refreshed \(age) ago"
    }
}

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
    private let presentation: ToolForm

    init(manager: SkillsManager, presentation: ToolForm = .sheet) {
        _manager = State(initialValue: manager)
        self.presentation = presentation
    }

    var body: some View {
        switch presentation {
        case .sheet: sheet
        case .page: page
        }
    }

    // MARK: - Page

    private var page: some View {
        VStack(spacing: 0) {
            ToolPageHeader(title: "Skills") {
                if manager.isConfigured {
                    TimelineView(.periodic(from: .now, by: 60)) { _ in
                        Text(refreshStatus.prefix(1).capitalized + refreshStatus.dropFirst())
                            .font(Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    refreshButton(tone: .outlined)
                }
            }
            VStack(alignment: .leading, spacing: Space.xl) {
                ToolBanner(scene: .skills, title: "Repertoire",
                           subtitle: "Install skills for each agent across all projects.")
                pageViewRow
                if showingMarketplaces {
                    MarketplaceManagementView(manager: manager, add: addMarketplace) { source in
                        sourceFilter = source.marketplace
                        query = ""
                        filter = .all
                        showingMarketplaces = false
                    }
                    .transition(.headerPage(reduceMotion: reduceMotion))
                } else {
                    pageContent
                        .transition(.headerPage(reduceMotion: reduceMotion))
                }
            }
            .padding(.horizontal, Space.xxxl)
            .padding(.top, Space.xxxl)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .motion(Motion.reveal, value: showingMarketplaces)
        .task { await manager.refresh() }
        .onChange(of: manager.marketplaceConfigurations) { _, sources in
            if let sourceFilter, !sources.contains(where: { $0.marketplace == sourceFilter }) {
                self.sourceFilter = nil
            }
        }
    }

    // Which list the page shows, with the action that list offers at the far end.
    private var pageViewRow: some View {
        let updatesDue = manager.updateCount > 0 && !showingMarketplaces
        return HStack(spacing: Space.md) {
            viewPills
            Spacer(minLength: Space.lg)
            if showingMarketplaces {
                ActionButton(title: "Add marketplace", tone: .dark, height: ControlHeight.md,
                             icon: "plus", action: addMarketplace)
                    .disabled(manager.isBusy)
                    .transition(.fadeIn)
            } else if updatesDue {
                updateAllButton
            }
        }
        .motion(updatesDue ? Motion.reveal : Motion.leave, value: updatesDue)
        .motion(Motion.reveal, value: showingMarketplaces)
    }

    @ViewBuilder private var pageContent: some View {
        if (!manager.hasLoaded || manager.isRefreshing) && manager.plugins.isEmpty {
            PaneMessage(icon: "shippingbox",
                        title: "Fetching repertoire",
                        detail: "Reading the marketplace and each agent's installations.")
        } else if manager.plugins.isEmpty {
            marketplaceSetup
        } else {
            let groups = packageGroups
            VStack(alignment: .leading, spacing: Space.lg) {
                if let notice = manager.catalogueNotice {
                    WarningStrip(notice)
                }
                ForEach(SkillHost.allCases) { host in
                    if let failure = manager.hostFailure(host) {
                        WarningStrip("\(host.title) plugin status could not be read. \(failure)")
                    }
                }
                HStack(spacing: Space.md) {
                    searchField
                    filterPills
                    Spacer(minLength: Space.lg)
                    sourceMenu
                }
                if groups.isEmpty {
                    noMatches
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: Space.xl) {
                            ForEach(groups, id: \.source.marketplace) { group in
                                SkillGroup(manager: manager, source: group.source, plugins: group.plugins,
                                           headed: true) { plugin, host in
                                    dialogs.show(uninstallDialog(manager: manager, plugin: plugin, host: host))
                                }
                            }
                        }
                        .padding(.bottom, Space.xxxl)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
        }
    }

    // MARK: - Sheet

    private var sheet: some View {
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
            viewPills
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
                refreshButton(tone: .sunken)
            }
        }
        .padding(.horizontal, Space.pane)
        .headerBand(Theme.background)
    }

    @ViewBuilder private var viewPills: some View {
        ChoicePill(title: "Skills", selected: !showingMarketplaces,
                   count: manager.plugins.count, height: ControlHeight.md) {
            showingMarketplaces = false
        }
        ChoicePill(title: "Marketplaces", selected: showingMarketplaces,
                   count: manager.marketplaceConfigurations.count, height: ControlHeight.md) {
            showingMarketplaces = true
        }
    }

    private func refreshButton(tone: ButtonTone) -> some View {
        ActionButton(title: manager.isRefreshing ? "Refreshing…" : "Refresh",
                     tone: tone,
                     height: ControlHeight.md,
                     icon: "arrow.clockwise") {
            Task { await manager.refresh() }
        }
        .contentTransition(.interpolate)
        .motion(Motion.reveal, value: manager.isRefreshing)
        .disabled(manager.isBusy)
        .appTooltip("Refresh all marketplaces and installed versions")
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
                    noMatches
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

    private var noMatches: some View {
        PaneMessage(icon: "line.3.horizontal.decrease.circle",
                    title: "No matching packages",
                    detail: "Try another search or filter.") {
            ActionButton(title: "Clear filters", tone: .outlined) {
                query = ""
                filter = .all
                sourceFilter = nil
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
            searchField
            filterPills
            if updatesDue {
                updateAllButton
            }
            Spacer(minLength: Space.lg)
            sourceMenu
        }
        .padding(.horizontal, Space.pane)
        .padding(.vertical, Space.lg)
        .motion(updatesDue ? Motion.reveal : Motion.leave, value: updatesDue)
    }

    private var searchField: some View {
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
    }

    @ViewBuilder private var filterPills: some View {
        ForEach(RepertoireFilter.allCases) { option in
            let count = filterCount(option)
            ChoicePill(title: option.title, selected: filter == option, count: count,
                       height: ControlHeight.md,
                       attention: option == .outdated && count > 0) {
                filter = option
            }
        }
    }

    private var updateAllButton: some View {
        ActionButton(title: manager.isUpdatingAll ? "Updating…" : "Update all",
                     tone: .attention, height: ControlHeight.md, icon: "arrow.down.to.line") {
            Task { await manager.updateAll() }
        }
        .contentTransition(.interpolate)
        .motion(Motion.reveal, value: manager.isUpdatingAll)
        .disabled(manager.isBusy)
        .transition(.fadeIn)
    }

    private var sourceMenu: some View {
        OptionMenu(value: manager.marketplaceConfigurations.first { $0.marketplace == sourceFilter }?.label ?? "All marketplaces",
                   height: ControlHeight.md) {
            [.item("All marketplaces", checked: sourceFilter == nil) { sourceFilter = nil }]
            + manager.marketplaceConfigurations.map { source in
                .item(source.label, checked: sourceFilter == source.marketplace) { sourceFilter = source.marketplace }
            }
        }
        .frame(width: SkillsMetrics.sourceMenuWidth)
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

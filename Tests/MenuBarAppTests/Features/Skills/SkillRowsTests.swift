import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct SkillRowsTests {
    private let scratch = ScratchDirectory(prefix: "skill-rows")

    private func cell(_ installation: SkillInstallation?, latest: String? = "2.0.0",
                      progress: SkillActionProgress? = nil, available: Bool = true) -> SkillCell {
        SkillCell.resolve(installation: installation, latestVersion: latest,
                          progress: progress, available: available)
    }

    @Test func aPackageThatIsNotInstalledOffersInstallOnlyWhereTheAgentExists() {
        #expect(cell(nil) == .install)
        #expect(cell(nil, available: false) == .missing)
    }

    @Test func anInstalledPackageShowsItsVersionItsUpdateOrThatItIsOff() {
        #expect(cell(.init(version: "2.0.0", enabled: true)) == .installed(version: "2.0.0"))
        #expect(cell(.init(version: "unknown", enabled: true)) == .installed(version: nil))
        #expect(cell(.init(version: "2.0.0", enabled: false)) == .disabled)
        #expect(cell(.init(version: "1.4.0", enabled: true)) == .updateDue(installed: "1.4.0", latest: "2.0.0"))
        #expect(cell(.init(version: "1.4.0", enabled: false)) == .updateDue(installed: "1.4.0", latest: "2.0.0"))
        #expect(cell(.init(version: "1.4.0", enabled: true), latest: nil) == .installed(version: "1.4.0"))
    }

    @Test func aWorkingCellNamesTheActionThroughItsSharedSteps() {
        let current = SkillInstallation(version: "2.0.0", enabled: true)
        let old = SkillInstallation(version: "1.4.0", enabled: true)
        #expect(cell(nil, progress: .checkingMarketplace) == .working("Installing…"))
        #expect(cell(nil, progress: .installing) == .working("Installing…"))
        #expect(cell(nil, progress: .checkingInstallation) == .working("Installing…"))
        #expect(cell(old, progress: .refreshingMarketplace) == .working("Updating…"))
        #expect(cell(old, progress: .updating) == .working("Updating…"))
        #expect(cell(current, progress: .uninstalling) == .working("Removing…"))
        #expect(cell(current, progress: .checkingInstallation) == .working("Removing…"))
    }

    @Test func anUpdateDueCellFitsItsColumn() {
        let view = SkillUpdateDue(installed: "1.10.0", latest: "1.11.0") {}
            .environment(TooltipPresenter())
        #expect(NSHostingView(rootView: view).fittingSize.width <= SkillsMetrics.hostColumnWidth)
    }

    @Test func everyRowStandsOneStepTallHoweverLongItsName() {
        let manager = SkillsManager(cacheURL: scratch.path("cache"), preferences: scratchDefaults())
        let source = SkillMarketplaceConfiguration(source: "/tmp/marketplace.json", sourceKind: .localFile,
                                                   marketplace: "team", label: "team")
        let names = ["daniel", "data-lake-integration-specialist", "master-data-catalog-specialist"]
        func height(rows: Int) -> CGFloat {
            let plugins = (0..<rows).map { index in
                SkillMarketplace.Plugin(
                    name: "\(names[index % names.count])-\(index)",
                    description: "Publish service events to the data lake with the right envelopes and topics, and more besides.",
                    version: "1.10.0", category: "Development", marketplace: "team")
            }
            let view = SkillGroup(manager: manager, source: source, plugins: plugins) { _, _ in }
                .environment(TooltipPresenter())
            let width = SkillsMetrics.sheetWidth - 2 * Space.pane
            return NSHostingController(rootView: view)
                .sizeThatFits(in: CGSize(width: width, height: 10_000)).height
        }
        #expect(height(rows: 11) - height(rows: 1) == 10 * SkillsMetrics.rowHeight)
    }
}

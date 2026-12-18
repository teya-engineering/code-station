import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct UnfoldingMenuTests {
    private typealias Stop = UnfoldingMenu.Stop

    private func option(_ label: String) -> UnfoldingMenu.Option {
        UnfoldingMenu.Option(label: label, icon: "folder", detail: "What picking it does.")
    }

    private var menu: UnfoldingMenu {
        UnfoldingMenu(rows: [
            .init(label: "Project", icon: "folder", subtitle: "Add a folder or clone from Git.",
                  options: [option("Add project"), option("Clone project")]),
            .init(label: "Workspace", icon: "square.stack.3d.up.fill", subtitle: "Scratch, or projects together.",
                  options: [option("Scratch"), option("With projects")]),
            .init(label: "New task", icon: "bolt.fill", subtitle: "A saved prompt you can run any time.")
        ])
    }

    private func height(of menu: UnfoldingMenu, open: Int? = nil) -> CGFloat {
        let host = NSHostingView(rootView: UnfoldingMenuView(menu: menu, open: .constant(open), run: { $0() })
            .frame(width: UnfoldingMenuMetrics.width))
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    @Test func restsAsThreeRowsAndGrowsByOneOpenRow() {
        #expect(menu.height(open: false) == 158)
        #expect(menu.height(open: true) == 236)
    }

    @Test func plainRowsAreAsTallAsTheDesignAsks() {
        let plain = UnfoldingMenu(rows: menu.rows.map {
            .init(label: $0.label, icon: $0.icon, subtitle: $0.subtitle)
        })
        #expect(height(of: plain) == 158)
    }

    @Test func theMenuKeepsItsPlaceWhicheverRowIsOpen() {
        #expect(height(of: menu) == 236)
        #expect(height(of: menu, open: 0) == 236)
        #expect(height(of: menu, open: 1) == 236)
    }

    @Test func atRestTheArrowsWalkTheRowsAndWrap() {
        #expect(menu.stops(open: nil) == [.row(0), .row(1), .row(2)])
        #expect(menu.stop(.down, from: .row(0), open: nil) == .row(1))
        #expect(menu.stop(.down, from: .row(2), open: nil) == .row(0))
        #expect(menu.stop(.up, from: .row(0), open: nil) == .row(2))
        #expect(menu.stop(.down, from: nil, open: nil) == .row(0))
        #expect(menu.stop(.up, from: nil, open: nil) == .row(2))
    }

    @Test func anOpenRowGivesItsHeadingAndOptionsInPlaceOfItself() {
        #expect(menu.stops(open: 1) == [.row(0), .heading(1), .option(row: 1, index: 0),
                                        .option(row: 1, index: 1), .row(2)])
        #expect(menu.stop(.down, from: .row(0), open: 1) == .heading(1))
        #expect(menu.stop(.down, from: .option(row: 1, index: 1), open: 1) == .row(2))
        #expect(menu.stop(.up, from: .option(row: 1, index: 0), open: 1) == .heading(1))
    }

    @Test func leftAndRightMoveBetweenARowsOptionsOnly() {
        #expect(menu.stop(.right, from: .option(row: 0, index: 0), open: 0) == .option(row: 0, index: 1))
        #expect(menu.stop(.left, from: .option(row: 0, index: 1), open: 0) == .option(row: 0, index: 0))
        #expect(menu.stop(.right, from: .option(row: 0, index: 1), open: 0) == .option(row: 0, index: 1))
        #expect(menu.stop(.left, from: .heading(0), open: 0) == .heading(0))
        #expect(menu.stop(.right, from: .row(2), open: 0) == .row(2))
    }

    @Test func aPlainRowNeverUnfolds() {
        #expect(menu.stops(open: 2) == [.row(0), .row(1), .row(2)])
    }

    @Test func escapeFoldsTheOpenRowBeforeItClosesTheMenu() {
        let presenter = MenuPresenter()
        presenter.show([.unfolding(menu)], at: .zero)
        presenter.unfolded = 0

        presenter.escape()
        #expect(presenter.unfolded == nil)
        #expect(presenter.isOpen)

        presenter.escape()
        #expect(!presenter.isOpen)
    }

    @Test func aReopenedMenuHasEveryRowClosed() {
        let presenter = MenuPresenter()
        presenter.show([.unfolding(menu)], at: .zero)
        presenter.unfolded = 1
        presenter.dismiss()

        presenter.show([.unfolding(menu)], at: .zero)

        #expect(presenter.unfolded == nil)
        #expect(presenter.unfolding?.rows.count == 3)
    }
}

import SwiftUI

struct SessionOverviewMetrics {
    static let sidebarWidth: CGFloat = 318
    static let drawerThreshold: CGFloat = 1000
    static let maximumWidth: CGFloat = 1720
    static let tile: CGFloat = 42
    static let changesBar: CGFloat = 76
    static let panelWidth: CGFloat = 380

    let size: CGSize
    var hasTabs = false
    private var height: CGFloat { size.height - (hasTabs ? ControlHeight.xl : 0) }
    var stacked: Bool { size.width <= 720 }
    var narrow: Bool { size.width <= 540 }
    var tight: Bool { size.width <= 860 }
    var tall: Bool { height >= 935 }
    var compact: Bool { height <= 865 }
    var spacious: Bool { tall && size.width >= 1022 }
    var commandFont: Font { spacious ? .mono(Typography.Size.detail) : Typography.data }
    var header: CGFloat { narrow ? 70 : stacked || compact ? 76 : tall ? 88 : 84 }
    var group: CGFloat {
        if hasTabs && compact && !stacked { return Space.lg }
        return stacked || compact ? Space.xl : tall ? Space.xxxl : Space.xxl
    }
    var inset: CGFloat { narrow ? Space.lg : stacked ? Space.xl : size.width <= 1012 ? Space.pane : Space.xxxl }
    var rowInset: CGFloat { narrow ? Space.md : size.width <= 1012 ? Space.lg : Space.xl }
    var gap: CGFloat { tight ? Space.md : rowInset }
    var titleGap: CGFloat { tall ? Space.lg : Space.md }
    var columnGap: CGFloat { tight ? Space.lg : group }
    var tableWidth: CGFloat { min(size.width, Self.maximumWidth) - 2 * inset }
    var projectsWidth: CGFloat { (tableWidth - columnGap) * 1.15 / 2.15 }
    var searchWidth: CGFloat { narrow ? 130 : stacked ? 154 : 192 }
    var rowHeight: CGFloat {
        if stacked { return 56 }
        switch height {
        case ...795: return 50
        case ...865: return 52
        case ...886: return 54
        case ..<935: return 58
        case ...970: return 60
        case ..<1060: return 64
        default: return 72
        }
    }
    var labelHeight: CGFloat { height <= 795 ? ControlHeight.md : ControlHeight.lg }
    var pagerHeight: CGFloat { tall ? 48 : compact ? 42 : 46 }
    var emptyListHeight: CGFloat { stacked ? 176 : tall ? 232 : compact ? 184 : 212 }
    var boardHeight: CGFloat { tall ? 72 : compact ? 60 : 68 }
    var showsOneProject: Bool { size.width <= 800 }
    var repositoryWidth: CGFloat {
        if showsOneProject { return 106 }
        return tight ? 146 : max(150, tableWidth * 0.19)
    }
    var statusWidth: CGFloat { tight ? 64 : max(72, tableWidth * 0.09) }
    var changesWidth: CGFloat { tight ? 88 : max(100, tableWidth * 0.12) }
    var dateWidth: CGFloat { tight ? 80 : max(112, tableWidth * 0.12) }
    var menuWidth: CGFloat { tight ? ControlHeight.sm : ControlHeight.md }
    var projectRowHeight: CGFloat { 52 }
    var shortcutRowMinimum: CGFloat { 44 }
}

import AppKit
import SwiftUI
import StationCore

// How fast the sidebar scrolls while a row is held near one of its edges. A SwiftUI
// scroll view does not scroll by itself under a drag, so a row could never be carried
// past the rows on screen.
enum SidebarAutoscroll {
    // How far in from each edge the scrolling starts. The same depth outside the list
    // counts too, so the pointer can rest over the heading or the bottom bar.
    static let band: CGFloat = 44
    static let fastest: CGFloat = 14
    static let tick: Duration = .milliseconds(16)

    // Points to scroll in one tick for a pointer at `y` in a list `height` tall:
    // negative goes up. It speeds up the deeper the pointer is in the band, so the user
    // can creep or race, and stops dead in the middle.
    static func step(at y: CGFloat, height: CGFloat) -> CGFloat {
        guard height > band * 2, y > -band, y < height + band else { return 0 }
        if y < band { return -fastest * min(1, (band - y) / band) }
        if y > height - band { return fastest * min(1, (y - (height - band)) / band) }
        return 0
    }
}

extension View {
    // Scrolls the list under a held sidebar row when the pointer nears its top or bottom.
    func sidebarAutoscroll(_ drag: SidebarDrag, position: Binding<ScrollPosition>) -> some View {
        modifier(SidebarAutoscrollModifier(drag: drag, position: position))
    }
}

private struct SidebarAutoscrollModifier: ViewModifier {
    let drag: SidebarDrag
    @Binding var position: ScrollPosition

    // Read each tick rather than drawn, so kept out of SwiftUI's view of things: a
    // change here must not lay the sidebar out again.
    private final class Geometry {
        var frame: CGRect = .zero
        var offset: CGFloat = 0
        var range: ClosedRange<CGFloat> = 0...0
    }

    @State private var geometry = Geometry()

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { geometry.frame = $0 }
            .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, scroll in
                geometry.offset = scroll.contentOffset.y
                let top = -scroll.contentInsets.top
                let bottom = max(top, scroll.contentSize.height + scroll.contentInsets.bottom
                    - scroll.containerSize.height)
                geometry.range = top...bottom
            }
            .task(id: drag.itemID == nil ? 0 : drag.lifts) { await follow() }
    }

    // Drop targets only hear the pointer while it moves over them, and a pointer held
    // still at the edge must keep the list going, so the pointer is read from the
    // window server each tick until the button goes up.
    private func follow() async {
        guard drag.itemID != nil else { return }
        while !Task.isCancelled, NSEvent.pressedMouseButtons & 1 != 0 {
            if let window = NSApp.keyWindow, let contentView = window.contentView {
                let point = window.convertPoint(fromScreen: NSEvent.mouseLocation)
                let x = point.x - geometry.frame.minX
                let y = contentView.bounds.height - point.y - geometry.frame.minY
                let step = (0...geometry.frame.width).contains(x)
                    ? SidebarAutoscroll.step(at: y, height: geometry.frame.height)
                    : 0
                let next = min(max(geometry.offset + step, geometry.range.lowerBound),
                               geometry.range.upperBound)
                if next != geometry.offset {
                    geometry.offset = next
                    position.scrollTo(y: next)
                }
            }
            try? await Task.sleep(for: SidebarAutoscroll.tick)
        }
    }
}

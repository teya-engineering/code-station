import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp

// Parts in even columns need the widest part's room in every column, so a caller can tell
// when the row is too short for one of them, even if the parts would fit in total.
@MainActor
struct EvenColumnsTests {
    private func part(_ width: CGFloat) -> some View {
        Color.clear.frame(idealWidth: width, maxWidth: .infinity, minHeight: 10, maxHeight: 10)
    }

    @Test func itsIdealWidthIsTheWidestPartTimesTheCount() {
        let row = EvenColumns { part(40); part(100); part(60) }.fixedSize()
        #expect(NSHostingView(rootView: row).fittingSize.width == 300)
    }

    @Test func anEndlessOfferGetsTheIdealWidthRatherThanEndlessRoom() {
        let size = NSHostingView(rootView: EndlessOffer { EvenColumns { part(40); part(100) } }).fittingSize
        #expect(size.width == 200)
    }

    @Test func everyColumnGetsAnEqualShareOfTheRoom() {
        var frames: [CGRect] = []
        let row = EvenColumns {
            ForEach([40, 100, 60] as [CGFloat], id: \.self) { ideal in
                part(ideal).onGeometryChange(for: CGRect.self) { $0.frame(in: .named("row")) } action: {
                    frames.append($0)
                }
            }
        }
        .coordinateSpace(name: "row")
        .frame(width: 450, height: 10)
        let host = NSHostingView(rootView: row)
        host.frame = NSRect(x: 0, y: 0, width: 450, height: 10)
        host.layoutSubtreeIfNeeded()
        #expect(frames.map(\.width) == [150, 150, 150])
        #expect(frames.map(\.minX).sorted() == [0, 150, 300])
    }
}

// Offers its child endless width, the way a parent asks how wide a part could grow.
private struct EndlessOffer: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: .infinity, height: nil)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

import AppKit
import Testing

@MainActor
func waitForLayout(_ view: NSView?, sourceLocation: SourceLocation = #_sourceLocation) async {
    let settled = await layoutSettles(view) { true }
    #expect(settled, "The layout did not settle", sourceLocation: sourceLocation)
}

// SwiftUI can finish a state change before AppKit moves the views. A click needs the
// final frames, including the bounds of any scroll view between the target and the window.
@MainActor
func layoutSettles(_ view: NSView?, when ready: () -> Bool) async -> Bool {
    guard let view else { return false }

    func measure(_ view: NSView, into frames: inout [CGRect]) {
        frames.append(view.frame)
        frames.append(view.bounds)
        for child in view.subviews { measure(child, into: &frames) }
    }

    var previous: [CGRect] = []
    var stable = 0
    return await waitUntil(timeout: .seconds(5)) {
        view.layoutSubtreeIfNeeded()
        guard ready() else {
            stable = 0
            previous.removeAll()
            return false
        }
        var frames: [CGRect] = []
        measure(view, into: &frames)
        stable = frames == previous ? stable + 1 : 0
        previous = frames
        return stable >= 2
    }
}

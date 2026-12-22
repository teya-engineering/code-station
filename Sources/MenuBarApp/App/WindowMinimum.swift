import SwiftUI
import StationCore

// The root of a window whose hosting controller takes its minimum size from the view.
// The controller asks for that minimum on every layout pass, and asking a whole window's
// content means measuring all of it, so even a one-character change paid for an extra
// pass over the window. Here the minimum comes from an empty frame, and the content sits
// in an overlay, which takes the frame's size without ever being measured for it.
// Nothing stops the content from asking for more than that minimum, so it is pinned to the
// top leading corner: if it ever overflows, only the trailing edge is cut, and the sidebar
// stays whole.
struct WindowMinimum<Content: View>: View {
    let width: CGFloat
    let height: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        Color.clear
            .frame(minWidth: width, maxWidth: .infinity, minHeight: height, maxHeight: .infinity)
            .overlay(alignment: .topLeading) { content }
    }
}

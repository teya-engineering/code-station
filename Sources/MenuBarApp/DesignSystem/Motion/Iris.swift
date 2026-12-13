import AppKit
import SwiftUI

// A surface that opens as a circle growing from one point, such as the stage opening from
// the seat that was clicked, and closes back onto it. It is a clip, not a scale, so a view
// holding AppKit-backed parts can use it.
private struct Iris: Shape {
    // From shut (0) to wide enough to show the whole view (1).
    var open: CGFloat
    let centre: CGPoint

    var animatableData: CGFloat {
        get { open }
        set { open = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let reach = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                     CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)]
            .map { hypot($0.x - centre.x, $0.y - centre.y) }
            .max() ?? 0
        let radius = reach * open
        return Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius,
                                      width: radius * 2, height: radius * 2))
    }
}

private struct IrisClip: ViewModifier {
    let open: CGFloat
    let centre: CGPoint

    func body(content: Content) -> some View {
        content.clipShape(Iris(open: open, centre: centre))
    }
}

extension AnyTransition {
    // `centre` is where the circle opens from, in the view's own space. Closing is faster
    // than opening. Under Reduce Motion it is a plain fade.
    static func iris(from centre: CGPoint, reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .opacity.animation(Motion.reveal) }
        let circle = AnyTransition.modifier(active: IrisClip(open: 0, centre: centre),
                                            identity: IrisClip(open: 1, centre: centre))
        return .asymmetric(insertion: circle.animation(Motion.stageOpen),
                           removal: circle.animation(Motion.stageClose))
    }
}

// Holds the window it sits in to the dark appearance for as long as it is on, whatever the
// person's own setting, and hands the window back when it is turned off or taken away.
struct DarkWindow: NSViewRepresentable {
    let isOn: Bool

    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ view: Anchor, context: Context) {
        view.isOn = isOn
    }

    static func dismantleNSView(_ view: Anchor, coordinator: ()) {
        view.isOn = false
    }

    final class Anchor: NSView {
        var isOn = false {
            didSet { if isOn != oldValue { apply() } }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        private func apply() {
            guard let window else { return }
            if isOn {
                window.appearance = NSAppearance(named: .darkAqua)
            } else if window.appearance != nil {
                window.appearance = nil
            }
        }
    }
}

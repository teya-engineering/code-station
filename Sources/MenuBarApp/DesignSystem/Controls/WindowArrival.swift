import AppKit
import SwiftUI

// Says when the view it sits behind has reached a window, which `onAppear` does not promise.
struct WindowArrival: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> Probe { Probe(action: action) }
    func updateNSView(_ view: Probe, context: Context) { view.action = action }

    final class Probe: NSView {
        var action: () -> Void

        init(action: @escaping () -> Void) {
            self.action = action
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            // The views around this one join the window in the same pass, so let it finish.
            DispatchQueue.main.async { [weak self] in
                guard let self, window != nil else { return }
                action()
            }
        }
    }
}

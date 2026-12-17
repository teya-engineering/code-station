import AppKit
import SwiftUI
import WebKit
import StationCore

struct DesignViewport: Equatable {
    private(set) var size = CGSize.zero
    private(set) var contentSize = CGSize.zero
    private(set) var fitBottomInset: CGFloat = 0
    private(set) var scale: CGFloat = 1
    private(set) var origin = CGPoint.zero
    private(set) var isFitted = true

    var contentFrame: CGRect {
        CGRect(origin: origin, size: CGSize(width: contentSize.width * scale,
                                           height: contentSize.height * scale))
    }

    // The gutter changes only fitting, not the artboard or the coordinates used to navigate it.
    private var fitHeight: CGFloat { max(min(1, size.height), size.height - fitBottomInset) }

    private var fitScale: CGFloat {
        guard size.width > 0, size.height > 0,
              contentSize.width > 0, contentSize.height > 0 else { return 1 }
        return min(1, size.width / contentSize.width, fitHeight / contentSize.height)
    }

    mutating func resize(to size: CGSize, contentSize: CGSize, fitBottomInset: CGFloat = 0) {
        guard size != self.size || contentSize != self.contentSize
                || fitBottomInset != self.fitBottomInset else { return }
        let change = CGSize(width: (size.width - self.size.width) / 2,
                            height: (size.height - self.size.height) / 2)
        self.size = size
        self.contentSize = contentSize
        self.fitBottomInset = fitBottomInset
        if isFitted {
            fit()
        } else {
            origin.x += change.width
            origin.y += change.height
            constrainOrigin()
        }
    }

    mutating func fit() {
        isFitted = true
        scale = fitScale
        origin = CGPoint(x: (size.width - contentSize.width * scale) / 2,
                         y: (fitHeight - contentSize.height * scale) / 2)
    }

    mutating func zoom(by factor: CGFloat, at point: CGPoint) {
        guard factor.isFinite, factor > 0 else { return }
        let next = min(4, max(min(0.1, fitScale), scale * factor))
        guard next != scale else { return }
        let ratio = next / scale
        origin = CGPoint(x: point.x - (point.x - origin.x) * ratio,
                         y: point.y - (point.y - origin.y) * ratio)
        scale = next
        isFitted = false
        constrainOrigin()
    }

    mutating func pan(by delta: CGSize) {
        guard delta.width.isFinite, delta.height.isFinite,
              delta.width != 0 || delta.height != 0 else { return }
        origin.x += delta.width
        origin.y += delta.height
        isFitted = false
        constrainOrigin()
    }

    private mutating func constrainOrigin() {
        // Keep part of the artboard reachable even after a long drag.
        let visibleWidth = min(48, size.width, contentFrame.width)
        let visibleHeight = min(48, size.height, contentFrame.height)
        origin.x = min(size.width - visibleWidth,
                       max(visibleWidth - contentFrame.width, origin.x))
        origin.y = min(size.height - visibleHeight,
                       max(visibleHeight - contentFrame.height, origin.y))
    }
}

@MainActor
final class DesignCanvasViewport: NSView {
    let webView: WKWebView
    private let artboard = ArtboardView()
    private(set) var viewport = DesignViewport()
    var onScale: ((CGFloat) -> Void)?
    var fitBottomInset: CGFloat = 0 {
        didSet {
            if fitBottomInset != oldValue { needsLayout = true }
        }
    }
    private var screen: DesignScreen?
    private var overflowWidth: CGFloat?
    private var overflowHeight: CGFloat?
    private var eventMonitor: Any?
    private var dragPoint: CGPoint?
    private var documentGeneration = 0

    override var isFlipped: Bool { true }

    init(webView: WKWebView) {
        self.webView = webView
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        layer?.backgroundColor = NSColor(Theme.sunken).cgColor
        addSubview(artboard)
        artboard.addSubview(webView)
    }

    required init?(coder: NSCoder) { nil }

    func configure(screen: DesignScreen?, reset: Bool) {
        documentGeneration += 1
        overflowWidth = nil
        overflowHeight = nil
        self.screen = screen
        if reset { viewport.fit() }
        needsLayout = true
    }

    func measureContent(width: CGFloat, height: CGFloat) {
        // Expanding the browser changes vw/vh and percentage-based layouts. Measure
        // overflow once per document so our resize cannot feed another expansion.
        guard overflowWidth == nil, overflowHeight == nil else { return }
        var changed = false
        if (screen?.width ?? 0) <= 0, width.isFinite, width > viewport.contentSize.width + 2 {
            overflowWidth = width
            changed = true
        }
        // A declared width is exact because it picks the design's breakpoint, but a
        // declared height is only the first screenful. Content that runs past it
        // would otherwise be cut off, since the canvas takes the scroll wheel.
        if height.isFinite, height > viewport.contentSize.height + 2 {
            overflowHeight = height
            changed = true
        }
        if changed { needsLayout = true }
    }

    override func layout() {
        super.layout()
        let width = screen?.width.flatMap { $0 > 0 ? CGFloat($0) : nil }
            ?? max(bounds.width, overflowWidth ?? 0)
        let height = max(screen?.height.flatMap { $0 > 0 ? CGFloat($0) : nil } ?? bounds.height,
                         overflowHeight ?? 0)
        viewport.resize(to: bounds.size,
                        contentSize: Self.boundedContentSize(CGSize(width: width, height: height)),
                        fitBottomInset: fitBottomInset)
        applyViewport()
    }

    // Page measurements and manifests can request arbitrarily large browser surfaces.
    // Bound both dimensions and area before WebKit allocates their backing stores.
    static func boundedContentSize(_ size: CGSize) -> CGSize {
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return .zero }
        let dimensionScale = min(1, 8192 / size.width, 8192 / size.height)
        let width = size.width * dimensionScale
        let height = size.height * dimensionScale
        let areaScale = min(1, sqrt(16_777_216 / (width * height)))
        return CGSize(width: width * areaScale, height: height * areaScale)
    }

    func fit() {
        layoutSubtreeIfNeeded()
        viewport.fit()
        applyViewport()
    }

    func zoom(by factor: CGFloat, at point: CGPoint) {
        viewport.zoom(by: factor, at: point)
        applyViewport()
    }

    func pan(by delta: CGSize) {
        viewport.pan(by: delta)
        applyViewport()
    }

    private func applyViewport() {
        guard viewport.size.width > 0, viewport.size.height > 0 else { return }
        // Browser zoom enforces a minimum text size, which changes wrapping at low
        // scales. Scale the artboard's coordinate system to keep its layout intact.
        if artboard.frame != viewport.contentFrame { artboard.frame = viewport.contentFrame }
        let contentBounds = CGRect(origin: .zero, size: viewport.contentSize)
        if artboard.bounds != contentBounds { artboard.bounds = contentBounds }
        if webView.frame != contentBounds { webView.frame = contentBounds }
        onScale?(viewport.scale)
    }

    private final class ArtboardView: NSView {
        override var isFlipped: Bool { true }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(convert(point, from: superview)) else { return nil }
        return super.hitTest(point)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopMonitoring()
        guard window != nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.scrollWheel, .magnify, .smartMagnify,
                       .otherMouseDown, .otherMouseDragged, .otherMouseUp]
        ) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self else { return false }
                return self.handle(event) == nil
            }
            return handled ? nil : event
        }
    }

    func stopMonitoring() {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
        dragPoint = nil
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window else { return event }
        let point = convert(event.locationInWindow, from: nil)
        let hit = window.contentView?.hitTest(event.locationInWindow)
        let inside = bounds.contains(point) && (hit === self || hit?.isDescendant(of: self) == true)
        guard inside || dragPoint != nil else { return event }

        switch event.type {
        case .scrollWheel:
            Task { @MainActor [weak self] in
                await self?.scroll(event, at: point, over: hit)
            }
        case .magnify:
            zoom(by: 1 + event.magnification, at: point)
        case .smartMagnify:
            fit()
        case .otherMouseDown where event.buttonNumber == 2:
            dragPoint = point
            NSCursor.closedHand.set()
        case .otherMouseDragged where event.buttonNumber == 2:
            guard let previous = dragPoint else { return event }
            pan(by: CGSize(width: point.x - previous.x, height: point.y - previous.y))
            dragPoint = point
        case .otherMouseUp where event.buttonNumber == 2:
            dragPoint = nil
            NSCursor.arrow.set()
        default:
            return event
        }
        return nil
    }

    func scroll(_ event: NSEvent, at point: CGPoint, over hit: NSView?) async {
        if let hit, hit === webView || hit.isDescendant(of: webView) {
            let generation = documentGeneration
            let location = webView.convert(point, from: self)
            let scrollsPage = try? await webView.evaluateJavaScript(
                "window.__codeStationHasScrollContainer?.(\(location.x), \(location.y), "
                    + "\(event.scrollingDeltaX), \(event.scrollingDeltaY))") as? Bool
            guard generation == documentGeneration, window != nil, hit.window === window else { return }
            if scrollsPage == true {
                // Keep WebKit's native scrolling, including trackpad momentum. Calling
                // the hit view directly avoids sending the event through our monitor again.
                hit.scrollWheel(with: event)
                return
            }
        }
        if event.hasPreciseScrollingDeltas {
            pan(by: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))
        } else {
            let direction: CGFloat = event.isDirectionInvertedFromDevice ? -1 : 1
            zoom(by: exp(event.scrollingDeltaY * direction * 0.08), at: point)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            fit()
        } else {
            dragPoint = convert(event.locationInWindow, from: nil)
            NSCursor.closedHand.set()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let previous = dragPoint else { return }
        let point = convert(event.locationInWindow, from: nil)
        pan(by: CGSize(width: point.x - previous.x, height: point.y - previous.y))
        dragPoint = point
    }

    override func mouseUp(with event: NSEvent) {
        dragPoint = nil
        NSCursor.arrow.set()
    }
}

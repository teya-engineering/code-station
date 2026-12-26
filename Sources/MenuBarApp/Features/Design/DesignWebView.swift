import AppKit
import SwiftUI
import WebKit
import StationCore

// What the desk shows round a design's sheet: the sheet's name, whether the agent is
// painting it now, and whether it wears the seal of a handoff that is still current.
struct DesignDesk: Equatable {
    var title: String
    var wet = false
    var sealed = false
}

struct DesignWebView: View {
    static let toolbarHeight: CGFloat = 28

    let url: URL
    let readAccessURL: URL
    let screen: DesignScreen?
    let revision: DesignArtifactRevision
    let reloadGeneration: Int
    let selectionEnabled: Bool
    let snapshotRequest: DesignSnapshotRequest?
    let onSelection: (DesignElementSelection) -> Void
    let onSnapshot: (NSImage?, DesignSnapshotRequest) -> Void
    var onViewport: ((Double) -> Void)? = nil
    var fitBottomInset: CGFloat = 0
    // A second opinion's notes on this screen, drawn as pins on the spots they are about.
    var pins: [DesignPin] = []
    var hotPin: String? = nil
    // Counted up when the pins should drop in again, such as when the panel opens or the
    // screen changes. Notes that simply arrive appear in place.
    var pinDrops = 0
    var onPin: ((String) -> Void)? = nil
    var onPinHover: ((String?) -> Void)? = nil
    // Nil lays the page edge to edge, the way a separate window or a reference shows it.
    var desk: DesignDesk? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var reading = DesignViewportReading()
    @State private var fitGeneration = 0
    @State private var zoomRequest = DesignZoomRequest()
    @State private var sweeps = 0

    private var percent: Int { Int((reading.scale * 100).rounded()) }

    var body: some View {
        VStack(spacing: 0) {
            // The desk and the marks round the sheet are laid behind and over the page
            // rather than beside it, so a sheet zoomed past the pane never widens the pane.
            DesignWebContent(
                url: url, readAccessURL: readAccessURL, screen: screen,
                revision: revision, reloadGeneration: reloadGeneration,
                selectionEnabled: selectionEnabled, snapshotRequest: snapshotRequest,
                fitGeneration: fitGeneration, zoomRequest: zoomRequest,
                onSelection: onSelection, onSnapshot: onSnapshot,
                onViewport: onViewport, onViewportChange: { reading = $0 },
                fitBottomInset: fitBottomInset, showsDesk: desk != nil,
                pins: pins, hotPin: hotPin, pinDrops: pinDrops, onPin: onPin, onPinHover: onPinHover)
                .background(alignment: .topLeading) {
                    if desk != nil {
                        DeskDots(origin: reading.frame.origin, scale: reading.scale)
                            .overlay(alignment: .topLeading) { sheetEdge }
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let desk {
                        deskMarks(desk)
                    }
                }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            zoomStrip
        }
        .onChange(of: desk?.wet) { was, now in
            // One sweep crosses the sheet when the agent puts the brush down.
            if was == true, now == false, !reduceMotion { sweeps += 1 }
        }
    }

    // The paper's soft edge, laid behind the page so it shows only round it.
    private var sheetEdge: some View {
        Rectangle()
            .fill(Theme.paper)
            .overlay(Rectangle().strokeBorder(Theme.border))
            .elevation(.floating)
            .frame(width: max(0, reading.frame.width), height: max(0, reading.frame.height))
            .offset(x: reading.frame.minX, y: reading.frame.minY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func deskMarks(_ desk: DesignDesk) -> some View {
        let frame = reading.frame
        let size = screen.flatMap { screen -> CGSize? in
            guard let width = screen.width, let height = screen.height, width > 0, height > 0 else { return nil }
            return CGSize(width: width, height: height)
        } ?? CGSize(width: frame.width / max(reading.scale, 0.001), height: frame.height / max(reading.scale, 0.001))
        return ZStack(alignment: .topLeading) {
            CropMarks(snaps: reading.fits)
                .frame(width: max(0, frame.width), height: max(0, frame.height))
                .offset(x: frame.minX, y: frame.minY)
            HStack(spacing: Space.md) {
                ArtboardTag(title: desk.title, size: size, sealed: desk.sealed)
                Spacer(minLength: Space.md)
                if desk.wet {
                    WetPaintTag()
                        .transition(.asymmetric(
                            insertion: reduceMotion ? .opacity
                                : .opacity.combined(with: .offset(y: -Space.md)).animation(Motion.pop),
                            removal: reduceMotion ? .opacity
                                : .opacity.combined(with: .offset(y: Space.xxxl)).animation(Motion.leave)))
                }
            }
            .frame(width: max(0, frame.width))
            .offset(x: frame.minX, y: frame.minY - ArtboardMetrics.tagGap - ArtboardMetrics.tagHeight)
            .motion(Motion.reveal, value: desk.wet)
            if desk.wet {
                FlowingDashes(colour: Theme.dotOn, lineWidth: 2, axis: .horizontal)
                    .frame(width: max(0, frame.width), height: 2)
                    .offset(x: frame.minX, y: frame.minY - 1)
                    .transition(.opacity)
            }
            if sweeps > 0 {
                SheetSweep()
                    .id(sweeps)
                    .frame(width: max(0, frame.width), height: max(0, frame.height))
                    .clipped()
                    .offset(x: frame.minX, y: frame.minY)
            }
            if reading.fits > 0, !reduceMotion {
                FitRipple(reach: max(frame.width, frame.height))
                    .id(reading.fits)
                    .position(x: frame.midX, y: frame.midY)
            }
        }
        .allowsHitTesting(false)
    }

    private var zoomStrip: some View {
        HStack(spacing: Space.md) {
            Text("Scroll to zoom · Drag to pan")
                .lineLimit(1)
                .foregroundStyle(.secondary)
                .appTooltip("Scrollable parts of the design scroll normally. Elsewhere, use the mouse wheel to zoom. "
                    + "Drag to pan, or middle-drag over controls. "
                    + "On a trackpad, pinch to zoom and use two fingers to pan. "
                    + "Double-click the canvas background to fit.")
            Spacer(minLength: 0)
            if desk != nil {
                ZoomSlider(scale: reading.scale,
                           range: reading.minimumScale...DesignViewport.scaleRange.upperBound) { scale in
                    zoomRequest = DesignZoomRequest(generation: zoomRequest.generation + 1, scale: scale)
                }
                ZoomPercentButton(percent: percent) {
                    zoomRequest = DesignZoomRequest(generation: zoomRequest.generation + 1, scale: 1)
                }
            } else {
                Text("\(percent)%")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Canvas zoom \(percent) percent")
            }
            FitButton(fitted: desk == nil ? nil : reading.isFitted) { fitGeneration += 1 }
        }
        .font(Typography.caption.weight(.medium))
        .padding(.horizontal, Space.lg)
        .frame(height: Self.toolbarHeight)
        .background(Theme.card)
        .overlay(alignment: .top) {
            Hairline()
        }
    }
}

// Asks the canvas for a zoom by a control that names a scale, such as the slider.
struct DesignZoomRequest: Equatable {
    var generation = 0
    var scale: CGFloat = 1
}

// The zoom as a number. It counts as the zoom changes, and a click goes to actual size.
private struct ZoomPercentButton: View {
    let percent: Int
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text("\(percent)%")
                .monospacedDigit()
                .foregroundStyle(hovering ? Color.primary : Color.secondary)
                .contentTransition(reduceMotion ? .identity : .numericText(value: Double(percent)))
                .frame(minWidth: Space.xxxl + Space.lg, alignment: .trailing)
                .padding(.horizontal, Space.xs)
                .frame(height: ControlHeight.xs)
                .background(hovering ? Theme.field : .clear, in: RoundedRectangle(cornerRadius: Radius.inset))
                .contentShape(RoundedRectangle(cornerRadius: Radius.inset))
        }
        .buttonStyle(.plain)
        .onPointerHover { hovering = $0 }
        .motion(Motion.hover, value: hovering)
        .appTooltip("Zoom to actual size")
        .accessibilityLabel("Canvas zoom \(percent) percent")
        .accessibilityHint("Zooms to actual size")
    }
}

// Fit, which on a desk reads Fitted while the sheet sits where a fit puts it. Nil keeps
// the plain word, for a page laid edge to edge.
private struct FitButton: View {
    let fitted: Bool?
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fits = 0

    var body: some View {
        Button {
            fits += 1
            action()
        } label: {
            HStack(spacing: Space.xs) {
                if let fitted {
                    Image(systemName: fitted ? "checkmark" : "arrow.down.right.and.arrow.up.left")
                        .font(Typography.caption.weight(.semibold))
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .actOut("fit", trigger: fits)
                }
                Text(fitted == true ? "Fitted" : "Fit")
                    .contentTransition(reduceMotion ? .opacity : .interpolate)
            }
            .foregroundStyle(fitted == true ? Color.secondary : Theme.accent)
            .padding(.horizontal, Space.sm)
            .frame(height: ControlHeight.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverLift()
        .motion(Motion.control, value: fitted)
        .accessibilityLabel(fitted == true ? "Design fitted to canvas" : "Fit design to canvas")
    }
}

// The tag that hangs above a sheet while the agent paints it.
private struct WetPaintTag: View {
    var body: some View {
        HStack(spacing: Space.xs) {
            Circle().strokeBorder(Theme.dotOn.opacity(0.6), lineWidth: 1)
                .frame(width: Space.xs, height: Space.xs)
            Text("WET PAINT")
                .font(.mono(Typography.Size.micro, .semibold))
                .kerning(0.6)
        }
        .foregroundStyle(Theme.dotOnText)
        .padding(.horizontal, Space.sm)
        .frame(height: ControlHeight.xs)
        .background(Theme.dotOn.opacity(0.13), in: RoundedRectangle(cornerRadius: Radius.tag))
        .overlay(RoundedRectangle(cornerRadius: Radius.tag).strokeBorder(Theme.dotOn.opacity(0.36)))
        .accessibilityLabel("The agent is changing this design")
    }
}

// One band of light crossing the sheet when a turn's changes are in.
private struct SheetSweep: View {
    @State private var crossed = false

    var body: some View {
        GeometryReader { geometry in
            LinearGradient(colors: [Theme.dotOn.opacity(0), Theme.dotOn.opacity(0.14), Theme.dotOn.opacity(0)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: geometry.size.width / 3)
                .offset(x: crossed ? geometry.size.width : -geometry.size.width / 3)
        }
        .onAppear { withAnimation(Motion.wash) { crossed = true } }
        .accessibilityHidden(true)
    }
}

// A ring that leaves the middle of the sheet once it has been fitted.
private struct FitRipple: View {
    let reach: CGFloat
    @State private var spread = false

    var body: some View {
        Circle()
            .stroke(Theme.accent.opacity(0.38), lineWidth: ArtboardMetrics.cropLine)
            .frame(width: spread ? reach : Space.xxxl * 1.6, height: spread ? reach : Space.xxxl * 1.6)
            .opacity(spread ? 0 : 0.9)
            .onAppear {
                withAnimation(Motion.ring.delay(Motion.controlDuration * 0.5)) { spread = true }
            }
            .accessibilityHidden(true)
    }
}

struct DesignWebContent: NSViewRepresentable {
    let url: URL
    let readAccessURL: URL
    let screen: DesignScreen?
    let revision: DesignArtifactRevision
    let reloadGeneration: Int
    let selectionEnabled: Bool
    let snapshotRequest: DesignSnapshotRequest?
    let fitGeneration: Int
    var zoomRequest = DesignZoomRequest()
    let onSelection: (DesignElementSelection) -> Void
    let onSnapshot: (NSImage?, DesignSnapshotRequest) -> Void
    // The page reports its own width rather than the view reporting its frame.
    // `window.innerWidth` is the number the design's CSS is resolved against, so it stays
    // right whatever sits between the view's bounds and the layout viewport.
    var onViewport: ((Double) -> Void)? = nil
    var onViewportChange: ((DesignViewportReading) -> Void)? = nil
    var fitBottomInset: CGFloat = 0
    var showsDesk = false
    var pins: [DesignPin] = []
    var hotPin: String? = nil
    var pinDrops = 0
    var onPin: ((String) -> Void)? = nil
    var onPinHover: ((String?) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> DesignCanvasViewport {
        Self.makeViewport(coordinator: context.coordinator)
    }

    static func makeViewport(coordinator: Coordinator) -> DesignCanvasViewport {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController.addUserScript(WKUserScript(
            source: Self.selectionScript,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true))
        configuration.userContentController.add(
            coordinator, name: Coordinator.messageName)
        WebPagePrinter.install(in: configuration.userContentController)

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = coordinator
        webView.allowsMagnification = false
        webView.underPageBackgroundColor = .white
        webView.isInspectable = true
        let viewport = DesignCanvasViewport(webView: webView)
        coordinator.viewport = viewport
        viewport.onChange = { [weak coordinator] reading in
            Task { @MainActor in coordinator?.onViewportChange?(reading) }
        }
        return viewport
    }

    func updateNSView(_ viewport: DesignCanvasViewport, context: Context) {
        viewport.fitBottomInset = fitBottomInset
        viewport.showsDesk = showsDesk
        let webView = viewport.webView
        context.coordinator.onSelection = onSelection
        context.coordinator.onSnapshot = onSnapshot
        context.coordinator.onViewport = onViewport
        context.coordinator.onViewportChange = onViewportChange
        context.coordinator.onPin = onPin
        context.coordinator.onPinHover = onPinHover
        context.coordinator.setPins(pins, hot: hotPin, drops: pinDrops, in: webView)
        context.coordinator.readAccessURL = readAccessURL
        context.coordinator.setSelection(selectionEnabled, in: webView)
        if context.coordinator.fitGeneration != fitGeneration {
            context.coordinator.fitGeneration = fitGeneration
            viewport.fit(glides: true)
        }
        if context.coordinator.zoomGeneration != zoomRequest.generation {
            context.coordinator.zoomGeneration = zoomRequest.generation
            viewport.zoom(to: zoomRequest.scale)
        }

        if let snapshotRequest,
           context.coordinator.snapshotID != snapshotRequest.id {
            context.coordinator.snapshotID = snapshotRequest.id
            context.coordinator.takeSnapshot(snapshotRequest, of: webView)
        }

        let fileKey = revision.files.map {
            "\($0.path):\($0.modified.timeIntervalSinceReferenceDate):\($0.size)"
        }.joined(separator: "|")
        let key = "\(url.path):\(fileKey):\(reloadGeneration)"
        guard context.coordinator.loadedKey != key else { return }
        let reset = context.coordinator.loadedURL != url
        context.coordinator.loadedURL = url
        context.coordinator.loadedKey = key
        context.coordinator.navigationPending = true
        viewport.configure(screen: screen, reset: reset)
        viewport.layoutSubtreeIfNeeded()
        webView.loadFileURL(url, allowingReadAccessTo: readAccessURL)
    }

    static func dismantleNSView(_ viewport: DesignCanvasViewport, coordinator: Coordinator) {
        viewport.stopMonitoring()
        let webView = viewport.webView
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(
            forName: Coordinator.messageName)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler,
                             WKDownloadDelegate {
        static let messageName = "codeStationDesignSelection"

        var loadedKey: String?
        var loadedURL: URL?
        var displayedURL: URL?
        var navigationPending = true
        var readAccessURL: URL?
        weak var viewport: DesignCanvasViewport?
        var fitGeneration = 0
        var zoomGeneration = 0
        var snapshotID: UUID?
        var selectionEnabled = false
        var onSelection: ((DesignElementSelection) -> Void)?
        var onSnapshot: ((NSImage?, DesignSnapshotRequest) -> Void)?
        var onViewport: ((Double) -> Void)?
        var onViewportChange: ((DesignViewportReading) -> Void)?
        var onPin: ((String) -> Void)?
        var onPinHover: ((String?) -> Void)?
        // The pins as last sent to the page, so they are sent again only when they change
        // and once more after every load. A drop asked for plays once, on the next send.
        var pinsState = "[], null"
        var appliedPins = ""
        var requestedDrops = 0
        var droppedPins = 0
        var pinsScript: String {
            let drop = requestedDrops != droppedPins
            return "window.__codeStationSetPins?.(\(pinsState), \(drop));"
        }

        func setPins(_ pins: [DesignPin], hot: String?, drops: Int = 0, in webView: WKWebView) {
            let list = (try? JSONEncoder().encode(pins)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
            let hotValue = (try? JSONEncoder().encode(hot)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
            pinsState = "\(list), \(hotValue)"
            requestedDrops = drops
            guard !navigationPending, appliedPins != pinsState || requestedDrops != droppedPins else { return }
            let script = pinsScript
            appliedPins = pinsState
            droppedPins = requestedDrops
            webView.evaluateJavaScript(script)
        }

        func setSelection(_ enabled: Bool, in webView: WKWebView) {
            guard selectionEnabled != enabled else { return }
            selectionEnabled = enabled
            webView.evaluateJavaScript("window.__codeStationSetSelection?.(\(enabled));")
        }

        func takeSnapshot(_ request: DesignSnapshotRequest, of webView: WKWebView) {
            let configuration = WKSnapshotConfiguration()
            if let rect = request.rect {
                let clipped = rect.intersection(webView.bounds)
                if !clipped.isNull, clipped.width > 1, clipped.height > 1 {
                    configuration.rect = clipped
                }
            }
            // Pins belong to the review, not the design, so no picture of the design has them.
            webView.evaluateJavaScript("window.__codeStationHidePins?.(true);") { [weak self] _, _ in
                webView.takeSnapshot(with: configuration) { image, _ in
                    webView.evaluateJavaScript("window.__codeStationHidePins?.(false);")
                    self?.onSnapshot?(image, request)
                }
            }
        }

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard message.name == Self.messageName,
                  let body = message.body as? [String: Any] else { return }

            if body["kind"] as? String == "viewport" {
                guard !navigationPending else { return }
                if let width = body["width"] as? Double { onViewport?(width) }
                if let width = body["contentWidth"] as? Double,
                   let height = body["contentHeight"] as? Double {
                    viewport?.measureContent(width: width, height: height)
                }
                return
            }

            if body["kind"] as? String == "pan" {
                if let x = body["x"] as? Double, let y = body["y"] as? Double {
                    viewport?.pan(by: CGSize(width: x, height: y))
                }
                return
            }
            if body["kind"] as? String == "fit" {
                // On a desk only the desk itself fits, never a double-click on the design.
                if viewport?.showsDesk != true { viewport?.fit() }
                return
            }
            if body["kind"] as? String == "pin" {
                if let id = body["id"] as? String { onPin?(id) }
                return
            }
            if body["kind"] as? String == "pinHover" {
                onPinHover?(body["id"] as? String)
                return
            }

            guard let selection = DesignElementSelection(message: body) else { return }
            onSelection?(selection)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            navigationPending = false
            let pins = pinsScript
            appliedPins = pinsState
            droppedPins = requestedDrops
            webView.evaluateJavaScript(
                "window.__codeStationSetSelection?.(\(selectionEnabled)); "
                    + "window.__codeStationReportViewport?.(); " + pins)
        }

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable
                        (WKNavigationActionPolicy) -> Void) {
            let scheme = navigationAction.request.url?.scheme?.lowercased()
            let allowed = ["file", "about", "data", "blob"].contains(scheme ?? "")
            // A web view drops a link's `download` attribute unless the app takes the
            // file itself, so a design's download button would do nothing.
            if allowed, navigationAction.shouldPerformDownload {
                decisionHandler(.download)
                return
            }
            let destination = navigationAction.request.url
            let sameDocument = destination?.fragment != nil
                && destination?.path == webView.url?.path
                && destination?.query == webView.url?.query
                && navigationAction.navigationType != .reload
            let loadsDocument = allowed && !sameDocument
                && navigationAction.targetFrame?.isMainFrame == true
            if loadsDocument {
                navigationPending = true
            }
            if scheme == "file", loadsDocument,
               let directory = readAccessURL, let url = navigationAction.request.url {
                let screen = DesignManifest.read(from: directory).screens.first {
                    DesignManifest.safeURL(for: $0, in: directory) == url
                }
                viewport?.configure(screen: screen, reset: displayedURL != url)
                viewport?.layoutSubtreeIfNeeded()
                displayedURL = url
            }
            decisionHandler(allowed ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction,
                     didBecome download: WKDownload) {
            download.delegate = self
        }

        func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                      suggestedFilename: String,
                      completionHandler: @escaping @MainActor @Sendable (URL?) -> Void) {
            guard let destination = FilePicker.saveFile(
                suggestedName: suggestedFilename, prompt: "Save",
                message: "Choose where to save the file from this design.") else {
                completionHandler(nil)
                return
            }
            // The save panel has already asked before replacing a file, and a download
            // fails when its destination exists.
            try? FileManager.default.removeItem(at: destination)
            completionHandler(destination)
        }
    }

    // Colours for marks drawn inside the page, which sit on paper that stays white in
    // dark mode, so they are always read in their light form.
    static func css(_ colour: Color) -> String {
        var hex = "#7c7e73"
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            guard let rgb = NSColor(colour).usingColorSpace(.sRGB) else { return }
            hex = String(format: "#%02x%02x%02x", Int((rgb.redComponent * 255).rounded()),
                         Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
        }
        return hex
    }

    // The picker draws a reticle over the element under the pointer: a frame with a handle
    // at each corner and a label naming the element and its size. It glides from one
    // element to the next, and flashes once when an element is picked. It lives in its own
    // layer, so the page's own styles are never touched.
    static let pickerHelpers = #"""
      var enabled = false;
      var highlighted = null;
      var reticle = null;
      const reticleColour = "\#(css(Theme.dotOn))";
      const reticleInk = "\#(css(Theme.paperInk))";
      const reticleCalm = window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;

      function makeReticle() {
        reticle = document.createElement("div");
        reticle.setAttribute("data-code-station-reticle", "");
        Object.assign(reticle.style, {position: "absolute", left: "0", top: "0", width: "0", height: "0",
          zIndex: "2147483646", pointerEvents: "none", boxSizing: "border-box", borderRadius: "5px",
          border: `1.5px solid ${reticleColour}`, background: `${reticleColour}1a`, opacity: "0",
          transition: reticleCalm ? "opacity 120ms ease-out"
            : "left 150ms cubic-bezier(.3,1.2,.45,1), top 150ms cubic-bezier(.3,1.2,.45,1), "
              + "width 150ms cubic-bezier(.3,1.2,.45,1), height 150ms cubic-bezier(.3,1.2,.45,1), opacity 120ms ease-out"});
        for (const [x, y] of [["left", "top"], ["right", "top"], ["left", "bottom"], ["right", "bottom"]]) {
          const handle = document.createElement("i");
          Object.assign(handle.style, {position: "absolute", width: "6px", height: "6px", borderRadius: "1.5px",
            background: "#fff", boxShadow: `0 0 0 1.5px ${reticleColour}`, [x]: "-4px", [y]: "-4px"});
          reticle.append(handle);
        }
        const label = document.createElement("b");
        Object.assign(label.style, {position: "absolute", left: "-1.5px", bottom: "calc(100% + 6px)",
          height: "18px", padding: "0 6px", borderRadius: "4px", background: reticleInk, color: "#fff",
          font: "600 10.5px/18px ui-monospace, SFMono-Regular, Menlo, monospace", whiteSpace: "nowrap",
          display: "flex", gap: "7px"});
        reticle.append(label);
      }

      function nameFor(element) {
        const classes = Array.from(element.classList).filter(Boolean).slice(0, 1);
        return element.tagName.toLowerCase() + (element.id ? `#${element.id}` : classes.length ? `.${classes[0]}` : "");
      }

      function clearHighlight() {
        highlighted = null;
        if (reticle) reticle.style.opacity = "0";
      }

      function highlight(element) {
        if (highlighted === element) return;
        if (!reticle) makeReticle();
        if (!reticle.isConnected) document.documentElement.appendChild(reticle);
        const first = !highlighted || reticle.style.opacity === "0";
        highlighted = element;
        const rect = element.getBoundingClientRect();
        const place = () => Object.assign(reticle.style, {left: `${rect.left + window.scrollX}px`,
          top: `${rect.top + window.scrollY}px`, width: `${rect.width}px`, height: `${rect.height}px`});
        if (first) {
          // A reticle that was hidden starts where it lands, rather than gliding from the last spot.
          const transition = reticle.style.transition;
          reticle.style.transition = "none";
          place();
          void reticle.offsetWidth;
          reticle.style.transition = transition;
        } else {
          place();
        }
        const label = reticle.lastChild;
        label.replaceChildren(nameFor(element));
        const size = document.createElement("small");
        Object.assign(size.style, {opacity: ".72", fontWeight: "400", fontSize: "10px"});
        size.textContent = `${Math.round(rect.width)} × ${Math.round(rect.height)}`;
        label.append(size);
        // Near the top of the page the label hangs under the element instead.
        const low = rect.top < 26;
        label.style.bottom = low ? "auto" : "calc(100% + 6px)";
        label.style.top = low ? "calc(100% + 6px)" : "auto";
        reticle.style.opacity = "1";
      }

      function flashReticle() {
        if (!reticle || reticleCalm || !reticle.animate) return;
        reticle.animate([{boxShadow: `0 0 0 0 ${reticleColour}66`}, {boxShadow: `0 0 0 10px ${reticleColour}00`}],
          {duration: 380, easing: "cubic-bezier(.2,.8,.2,1)"});
      }

      function selectorFor(element) {
        if (element.id) return `#${CSS.escape(element.id)}`;
        const parts = [];
        let current = element;
        while (current && current.nodeType === Node.ELEMENT_NODE && current !== document.body) {
          let part = current.tagName.toLowerCase();
          const classes = Array.from(current.classList).filter(Boolean).slice(0, 2);
          if (classes.length) part += classes.map(value => `.${CSS.escape(value)}`).join("");
          const siblings = current.parentElement
            ? Array.from(current.parentElement.children).filter(item => item.tagName === current.tagName)
            : [];
          if (siblings.length > 1) part += `:nth-of-type(${siblings.indexOf(current) + 1})`;
          parts.unshift(part);
          current = current.parentElement;
        }
        return parts.join(" > ");
      }
    """#

    static let pickerEvents = #"""
      document.addEventListener("mouseover", event => {
        if (enabled && !event.target.closest?.("[data-code-station-pins], [data-code-station-reticle]")) highlight(event.target);
      }, true);

      document.addEventListener("click", event => {
        if (!enabled || event.target.closest?.("[data-code-station-pins]")) return;
        event.preventDefault();
        event.stopImmediatePropagation();
        const element = event.target;
        const rect = element.getBoundingClientRect();
        flashReticle();
        window.webkit.messageHandlers.codeStationDesignSelection.postMessage({
          selector: selectorFor(element),
          tag: element.tagName.toLowerCase(),
          text: (element.innerText || element.getAttribute("aria-label") || "").trim().slice(0, 160),
          rect: {x: rect.x, y: rect.y, width: rect.width, height: rect.height}
        });
      }, true);
    """#

    private static let selectionScript = #"""
    (() => {
    \#(Self.pickerHelpers)

      var reportedViewport = "";
      function reportViewport() {
        const width = window.innerWidth;
        const root = document.documentElement;
        const body = document.body;
        const contentWidth = Math.max(root.scrollWidth, body?.scrollWidth || 0,
          body?.getBoundingClientRect().right || 0);
        const contentHeight = Math.max(root.scrollHeight, body?.scrollHeight || 0,
          body?.getBoundingClientRect().bottom || 0);
        const key = `${width}:${contentWidth}:${contentHeight}`;
        if (key === reportedViewport || !width) return;
        reportedViewport = key;
        window.webkit.messageHandlers.codeStationDesignSelection.postMessage({
          kind: "viewport", width, contentWidth, contentHeight
        });
      }
      reportViewport();
      window.__codeStationReportViewport = () => {
        reportedViewport = "";
        reportViewport();
      };
      window.addEventListener("resize", reportViewport);
      window.addEventListener("load", reportViewport);
      new ResizeObserver(reportViewport).observe(document.documentElement);
      if (document.body) new ResizeObserver(reportViewport).observe(document.body);

      window.__codeStationHasScrollContainer = (x, y, deltaX, deltaY) => {
        const phaseOnly = !deltaX && !deltaY;
        let element = document.elementFromPoint(x, y);
        while (element?.shadowRoot?.elementFromPoint) {
          const child = element.shadowRoot.elementFromPoint(x, y);
          if (!child || child === element) break;
          element = child;
        }
        for (; element; element = element.parentElement || element.getRootNode().host) {
          const style = getComputedStyle(element);
          const root = element === document.scrollingElement;
          const scrollable = overflow => /^(auto|scroll|overlay)$/.test(overflow)
            || (root && overflow === "visible");
          // Nested scroll areas keep the gesture at their edges. The page itself
          // must release it so zoom cannot leave part of the artboard out of reach.
          const scrolls = (overflow, delta, offset, range) => {
            if ((!delta && !phaseOnly) || !scrollable(overflow) || range <= 0) return false;
            if (!root || phaseOnly) return true;
            return delta > 0 ? offset > 1 : offset < range - 1;
          };
          const horizontalRange = element.scrollWidth - element.clientWidth;
          const left = element.scrollLeft + (style.direction === "rtl" ? horizontalRange : 0);
          if (scrolls(style.overflowX, deltaX, left, horizontalRange)
              || scrolls(style.overflowY, deltaY, element.scrollTop, element.scrollHeight - element.clientHeight)) return true;
        }
        return false;
      };

      let drag = null;
      let suppressClick = false;
      let dragCursor = "";
      let dragUserSelect = "";
      function stopDrag() {
        if (drag?.active) {
          document.documentElement.style.cursor = dragCursor;
          document.documentElement.style.userSelect = dragUserSelect;
        }
        drag = null;
      }

      document.addEventListener("mousedown", event => {
        suppressClick = false;
        if (enabled || event.button !== 0) return;
        // Form editing and native drag controls own their drag gestures. A simple
        // click elsewhere still reaches the prototype, including custom controls.
        if (event.target.closest('input, textarea, select, [contenteditable]:not([contenteditable="false"]), '
            + '[draggable="true"], [role="slider"], [role="scrollbar"], canvas')) return;
        drag = {x: event.screenX, y: event.screenY, active: false};
      }, true);

      document.addEventListener("mousemove", event => {
        if (!drag) return;
        if (!(event.buttons & 1)) { stopDrag(); return; }
        const x = event.screenX - drag.x;
        const y = event.screenY - drag.y;
        if (!drag.active && Math.hypot(x, y) < 4) return;
        if (!drag.active) {
          drag.active = true;
          clearHighlight();
          dragCursor = document.documentElement.style.cursor;
          dragUserSelect = document.documentElement.style.userSelect;
          document.documentElement.style.cursor = "grabbing";
          document.documentElement.style.userSelect = "none";
          window.getSelection()?.removeAllRanges();
        }
        suppressClick = true;
        event.preventDefault();
        event.stopImmediatePropagation();
        drag.x = event.screenX;
        drag.y = event.screenY;
        window.webkit.messageHandlers.codeStationDesignSelection.postMessage({kind: "pan", x, y});
      }, true);

      document.addEventListener("mouseup", event => {
        if (drag?.active) {
          event.preventDefault();
          event.stopImmediatePropagation();
        }
        stopDrag();
      }, true);
      document.addEventListener("dragstart", event => {
        if (drag) event.preventDefault();
      }, true);
      window.addEventListener("blur", stopDrag);
      document.addEventListener("click", event => {
        if (!suppressClick) return;
        suppressClick = false;
        event.preventDefault();
        event.stopImmediatePropagation();
      }, true);
      document.addEventListener("dblclick", event => {
        if (enabled || (event.target !== document.body && event.target !== document.documentElement)) return;
        event.preventDefault();
        event.stopImmediatePropagation();
        window.webkit.messageHandlers.codeStationDesignSelection.postMessage({kind: "fit"});
      }, true);

      // A second opinion's pins, in a layer of their own above the design. Each sits on the
      // element its note names, or on the box the reviewer drew, and follows the page as
      // it lays out again. They are buttons named by their note, so they can be reached
      // and read like any other control.
      var pins = [];
      var hotPin = null;
      var pinsHidden = false;
      var pinLayer = null;
      const pinColours = {must: "\#(css(Theme.deletion))", should: "\#(css(Theme.attention))",
                          look: "\#(css(Theme.pinNeutral))", kept: "\#(css(Theme.dotOn))"};
      const pinsCalm = window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
      function post(message) {
        window.webkit.messageHandlers.codeStationDesignSelection.postMessage(message);
      }
      function pinRect(pin) {
        if (pin.selector) {
          try {
            const element = document.querySelector(pin.selector);
            if (element) {
              const rect = element.getBoundingClientRect();
              return {x: rect.left + window.scrollX, y: rect.top + window.scrollY, w: rect.width, h: rect.height};
            }
          } catch (error) {}
        }
        if (pin.box) return {x: pin.box.x, y: pin.box.y, w: pin.box.width, h: pin.box.height};
        return null;
      }
      // A pin is a teardrop with its point on the spot. `drop` lets them fall in one after
      // another, for when the person opened the panel or changed screen.
      function drawPins(drop) {
        if (!pinLayer) {
          pinLayer = document.createElement("div");
          pinLayer.setAttribute("data-code-station-pins", "");
          Object.assign(pinLayer.style, {position: "absolute", left: "0", top: "0", width: "0", height: "0",
            zIndex: "2147483647", pointerEvents: "none"});
        }
        if (!pinLayer.isConnected) document.documentElement.appendChild(pinLayer);
        pinLayer.replaceChildren();
        pinLayer.style.display = pinsHidden ? "none" : "";
        let order = 0;
        for (const pin of pins) {
          const rect = pinRect(pin);
          if (!rect) continue;
          const colour = pin.kept ? pinColours.kept : pinColours[pin.severity] || pinColours.look;
          const hot = pin.id === hotPin;
          const outline = document.createElement("div");
          Object.assign(outline.style, {position: "absolute", left: `${rect.x - 4}px`, top: `${rect.y - 3}px`,
            width: `${rect.w + 8}px`, height: `${rect.h + 6}px`, boxSizing: "border-box", borderRadius: "6px",
            border: `1.5px ${hot ? "solid" : "dashed"} ${colour}`, background: hot ? `${colour}22` : "transparent",
            opacity: hot ? "1" : "0.7", pointerEvents: "none", transition: "background-color 120ms, opacity 120ms"});
          const button = document.createElement("button");
          button.type = "button";
          button.textContent = pin.kept ? "✓" : String(pin.number);
          button.title = pin.label;
          button.setAttribute("aria-label", pin.kept ? `${pin.label} Kept.` : pin.label);
          Object.assign(button.style, {position: "absolute", left: `${rect.x + rect.w - 11}px`, top: `${rect.y - 11}px`,
            width: "22px", height: "22px", borderRadius: "50% 50% 50% 3px", border: "2px solid #fff", background: colour,
            color: "#fff", font: "600 11px -apple-system, system-ui, sans-serif", padding: "0", margin: "0",
            cursor: "pointer", pointerEvents: "auto", transformOrigin: "0 100%",
            transform: hot ? "scale(1.18)" : "none",
            transition: pinsCalm ? "none" : "transform 300ms cubic-bezier(.3,1.4,.45,1), box-shadow 120ms",
            boxShadow: hot ? `0 0 0 3px ${colour}55` : "0 1px 3px rgba(0,0,0,.28)"});
          if (drop && !pinsCalm && button.animate) {
            const timing = {duration: 460, delay: order * 70 + 120, easing: "cubic-bezier(.2,.8,.2,1)", fill: "backwards"};
            button.animate([
              {opacity: 0, transform: "translate(7px, -20px) scale(.9)"},
              {opacity: 1, transform: "translate(0, 2px) scale(1.06, .92)", offset: .55},
              {transform: "translate(0, -2px)", offset: .78},
              {transform: hot ? "scale(1.18)" : "none"}], timing);
            outline.animate([{opacity: 0}, {opacity: hot ? 1 : 0.7}], timing);
          }
          order += 1;
          button.addEventListener("click", event => {
            event.preventDefault();
            event.stopImmediatePropagation();
            post({kind: "pin", id: pin.id});
          }, true);
          button.addEventListener("mouseenter", () => post({kind: "pinHover", id: pin.id}));
          button.addEventListener("mouseleave", () => post({kind: "pinHover", id: null}));
          pinLayer.append(outline, button);
        }
      }
      window.__codeStationSetPins = (list, hot, drop) => {
        pins = Array.isArray(list) ? list : [];
        hotPin = hot || null;
        drawPins(Boolean(drop));
      };
      window.__codeStationHidePins = hidden => {
        pinsHidden = Boolean(hidden);
        if (pinLayer) pinLayer.style.display = pinsHidden ? "none" : "";
      };
      new ResizeObserver(() => { if (pins.length) drawPins(false); }).observe(document.documentElement);

      window.__codeStationSetSelection = value => {
        stopDrag();
        enabled = Boolean(value);
        document.documentElement.style.cursor = enabled ? "crosshair" : "";
        if (!enabled) clearHighlight();
      };

    \#(Self.pickerEvents)
    })();
    """#
}

// One note's pin on the canvas: where it goes and how it reads.
struct DesignPin: Encodable, Equatable {
    let id: String
    var selector: String?
    var box: DesignSecondOpinion.Box?
    let severity: String
    let number: Int
    let label: String
    var kept = false
}

extension DesignElementSelection {
    init?(message body: [String: Any]) {
        guard let selector = body["selector"] as? String,
              let tag = body["tag"] as? String,
              let rect = body["rect"] as? [String: Any],
              let x = rect["x"] as? Double,
              let y = rect["y"] as? Double,
              let width = rect["width"] as? Double,
              let height = rect["height"] as? Double else { return nil }
        self.init(
            selector: selector,
            tag: tag,
            text: (body["text"] as? String ?? "").trimmed,
            rect: CGRect(x: x, y: y, width: width, height: height))
    }

    func reference(at place: String) -> String {
        let label = text.isEmpty ? tag.uppercased() : "\"\(text)\""
        return "Refine \(label) at \(place). "
    }
}

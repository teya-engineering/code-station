import AppKit
import Testing
import WebKit
@testable import MenuBarApp
@testable import StationCore

struct DesignViewportTests {
    @Test func fittedTallArtboardOverlapsOneThirdOfTheMinimizedConversation() {
        var viewport = DesignViewport()
        let artboard = CGSize(width: 1440, height: 1142)
        let gutter = FloatingConversationLayout.minimizedCanvasGutter
        let pillHeight = FloatingConversationLayout.minimizedSize.height
        for size in [CGSize(width: 1440, height: 831), CGSize(width: 600, height: 400)] {
            viewport.resize(to: size, contentSize: artboard, fitBottomInset: gutter)
            let pillTop = size.height - FloatingConversationLayout.minimizedBottomInset - pillHeight
            #expect(abs(viewport.contentFrame.maxY - pillTop - pillHeight / 3) < 0.001)
            #expect(abs(viewport.contentFrame.midY - (size.height / 2 - gutter / 2)) < 0.001)
            #expect(abs(viewport.contentFrame.minY) < 0.001)
            #expect(viewport.contentFrame.minX >= 0)
            #expect(viewport.contentFrame.maxX <= size.width)
            #expect(viewport.contentSize == artboard)
        }
    }

    @Test func widthLimitedArtboardStaysCenteredAboveTheGutterWithoutForcingOverlap() {
        var viewport = DesignViewport()
        let size = CGSize(width: 480, height: 700)
        let gutter = FloatingConversationLayout.minimizedCanvasGutter
        viewport.resize(to: size, contentSize: CGSize(width: 1440, height: 900), fitBottomInset: gutter)
        #expect(viewport.scale == 1.0 / 3)
        #expect(abs(viewport.contentFrame.midY - (size.height - gutter) / 2) < 0.001)
        #expect(viewport.contentFrame.maxY < size.height - 12 - 56)
    }

    @Test func conversationGutterPreservesManualNavigationUntilFit() {
        var viewport = DesignViewport()
        let artboard = CGSize(width: 1440, height: 1142)
        let size = CGSize(width: 1000, height: 700)
        let gutter = FloatingConversationLayout.minimizedCanvasGutter
        viewport.resize(to: size, contentSize: artboard, fitBottomInset: gutter)
        let fitted = viewport.contentFrame
        viewport.zoom(by: 2, at: CGPoint(x: 400, y: 300))
        viewport.pan(by: CGSize(width: 60, height: 30))
        let manual = viewport.contentFrame
        for inset: CGFloat in [0, gutter, 0, gutter] {
            viewport.resize(to: size, contentSize: artboard, fitBottomInset: inset)
            #expect(viewport.contentFrame == manual)
            #expect(!viewport.isFitted)
        }
        viewport.fit()
        #expect(viewport.contentFrame == fitted)
        viewport.resize(to: size, contentSize: artboard)
        #expect(abs(viewport.contentFrame.height - size.height) < 0.001)
        viewport.resize(to: size, contentSize: artboard, fitBottomInset: gutter)
        #expect(viewport.contentFrame == fitted)

        viewport.pan(by: CGSize(width: 60, height: 30))
        let origin = viewport.origin
        let scale = viewport.scale
        viewport.resize(to: CGSize(width: 1200, height: 800), contentSize: artboard, fitBottomInset: gutter)
        #expect(viewport.scale == scale)
        #expect(viewport.origin == CGPoint(x: origin.x + 100, y: origin.y + 50))
    }

    @Test func gutterInAShortWorkspaceKeepsFittingAndZoomFinite() {
        var viewport = DesignViewport()
        viewport.resize(to: CGSize(width: 200, height: 20),
                        contentSize: CGSize(width: 1440, height: 900),
                        fitBottomInset: FloatingConversationLayout.minimizedCanvasGutter)
        #expect(viewport.scale > 0)
        #expect(viewport.contentFrame.minY >= 0)
        viewport.zoom(by: 2, at: CGPoint(x: 100, y: 10))
        #expect(viewport.origin.x.isFinite && viewport.origin.y.isFinite)
    }

    @Test func theWholeArtboardFitsAndStaysCenteredOnResize() {
        var viewport = DesignViewport()
        let artboard = CGSize(width: 1440, height: 900)
        viewport.resize(to: CGSize(width: 960, height: 800), contentSize: artboard)
        #expect(viewport.scale == 2.0 / 3)
        #expect(viewport.contentFrame == CGRect(x: 0, y: 100, width: 960, height: 600))

        viewport.resize(to: CGSize(width: 480, height: 700), contentSize: artboard)
        #expect(viewport.contentFrame == CGRect(x: 0, y: 200, width: 480, height: 300))

        viewport.resize(to: CGSize(width: 1800, height: 600), contentSize: artboard)
        #expect(viewport.contentFrame == CGRect(x: 420, y: 0, width: 960, height: 600))
    }

    @Test func zoomKeepsTheSameDesignPointUnderThePointer() {
        var viewport = DesignViewport()
        viewport.resize(to: CGSize(width: 720, height: 600),
                        contentSize: CGSize(width: 1440, height: 900))
        let pointer = CGPoint(x: 500, y: 300)
        let designPoint = CGPoint(x: (pointer.x - viewport.origin.x) / viewport.scale,
                                  y: (pointer.y - viewport.origin.y) / viewport.scale)
        viewport.zoom(by: 2, at: pointer)
        #expect(viewport.scale == 1)
        #expect(viewport.origin.x + designPoint.x * viewport.scale == pointer.x)
        #expect(viewport.origin.y + designPoint.y * viewport.scale == pointer.y)
        #expect(!viewport.isFitted)

        viewport.zoom(by: 0.5, at: pointer)
        #expect(viewport.contentFrame == CGRect(x: 0, y: 75, width: 720, height: 450))
    }

    @Test func manualNavigationSurvivesResizeAndFitRestoresTheWholeDesign() {
        var viewport = DesignViewport()
        let artboard = CGSize(width: 1440, height: 900)
        viewport.resize(to: CGSize(width: 720, height: 600), contentSize: artboard)
        viewport.zoom(by: 2, at: CGPoint(x: 360, y: 300))
        viewport.pan(by: CGSize(width: 80, height: 40))
        let origin = viewport.origin
        viewport.resize(to: CGSize(width: 920, height: 700), contentSize: artboard)
        #expect(viewport.scale == 1)
        #expect(viewport.origin == CGPoint(x: origin.x + 100, y: origin.y + 50))
        viewport.pan(by: CGSize(width: 100_000, height: -100_000))
        #expect(viewport.contentFrame.intersection(CGRect(origin: .zero, size: viewport.size)).width >= 48)
        #expect(viewport.contentFrame.intersection(CGRect(origin: .zero, size: viewport.size)).height >= 48)
        viewport.fit()
        #expect(viewport.isFitted)
        #expect(abs(viewport.contentFrame.minX) < 0.001)
        #expect(abs(viewport.contentFrame.width - 920) < 0.001)
    }

    @Test func onADeskTheFittedSheetKeepsRoomForItsTagMarksAndTheConversationTab() {
        var viewport = DesignViewport()
        viewport.margins = .desk
        let margins = DeskMargins.desk
        // Height limited: the sheet sits between the tag strip and the tab strip.
        viewport.resize(to: CGSize(width: 1400, height: 700), contentSize: CGSize(width: 1440, height: 900))
        #expect(abs(viewport.contentFrame.minY - margins.top) < 0.001)
        #expect(abs(viewport.contentFrame.maxY - (700 - margins.bottom)) < 0.001)
        #expect(abs(viewport.contentFrame.midX - 700) < 0.001)
        // Width limited: the sides keep their margin and the sheet stays centred in the room.
        viewport.resize(to: CGSize(width: 600, height: 900), contentSize: CGSize(width: 1440, height: 900))
        #expect(abs(viewport.contentFrame.minX - margins.sides) < 0.001)
        #expect(abs(viewport.contentFrame.maxX - (600 - margins.sides)) < 0.001)
        #expect(abs(viewport.contentFrame.midY - (margins.top + (900 - margins.top - margins.bottom) / 2)) < 0.001)
        // A small design is never blown up past actual size.
        viewport.resize(to: CGSize(width: 1400, height: 900), contentSize: CGSize(width: 400, height: 300))
        #expect(viewport.scale == 1)
    }

    @Test func zoomingToAScaleKeepsThePaneCentreStillAndStaysInRange() {
        var viewport = DesignViewport()
        viewport.resize(to: CGSize(width: 720, height: 600), contentSize: CGSize(width: 1440, height: 900))
        let centre = CGPoint(x: 360, y: 300)
        let designPoint = CGPoint(x: (centre.x - viewport.origin.x) / viewport.scale,
                                  y: (centre.y - viewport.origin.y) / viewport.scale)
        viewport.zoom(to: 1)
        #expect(viewport.scale == 1)
        #expect(abs(viewport.origin.x + designPoint.x - centre.x) < 0.001)
        #expect(abs(viewport.origin.y + designPoint.y - centre.y) < 0.001)
        #expect(!viewport.isFitted)
        viewport.zoom(to: 100)
        #expect(viewport.scale == DesignViewport.scaleRange.upperBound)
        viewport.zoom(to: 0.0001)
        #expect(viewport.scale == viewport.minimumScale)
        viewport.zoom(to: .nan)
        #expect(viewport.scale == viewport.minimumScale)
    }

    @Test func zoomLimitsStillAllowVeryLargeArtboardsToFit() {
        var viewport = DesignViewport()
        viewport.resize(to: CGSize(width: 320, height: 200),
                        contentSize: CGSize(width: 10_000, height: 10_000))
        #expect(viewport.scale == 0.02)
        viewport.zoom(by: 0.001, at: CGPoint(x: 160, y: 100))
        #expect(viewport.scale == 0.02)
        viewport.zoom(by: 100_000, at: CGPoint(x: 160, y: 100))
        #expect(viewport.scale == 4)
    }
}

@MainActor
@Suite(.serialized)
struct DesignWebViewportTests {
    private final class ScrollReceiver: NSView {
        var events: [NSEvent] = []
        override func scrollWheel(with event: NSEvent) { events.append(event) }
    }

    @MainActor
    private final class Pane {
        let coordinator = DesignWebContent.Coordinator()
        let view: DesignCanvasViewport
        let window: NSWindow
        var webView: WKWebView { view.webView }

        init(screen: DesignScreen? = DesignScreen(id: "test", title: "Test", path: "index.html",
                                                 width: 1440, height: 900)) {
            view = DesignWebContent.makeViewport(coordinator: coordinator)
            view.frame = CGRect(x: 0, y: 0, width: 720, height: 600)
            window = NSWindow(contentRect: view.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            view.configure(screen: screen, reset: true)
            view.layoutSubtreeIfNeeded()
        }

        func close() {
            DesignWebContent.dismantleNSView(view, coordinator: coordinator)
            window.contentView = nil
            window.close()
        }

        func load(_ html: String, from directory: URL? = nil) async throws {
            if let directory {
                let url = directory.appendingPathComponent("index.html")
                try html.write(to: url, atomically: true, encoding: .utf8)
                coordinator.readAccessURL = directory
                webView.loadFileURL(url, allowingReadAccessTo: directory)
            } else {
                webView.loadHTMLString(html, baseURL: nil)
            }
            let deadline = ContinuousClock.now + .seconds(15)
            while ContinuousClock.now < deadline {
                if !webView.isLoading,
                   (try? await webView.evaluateJavaScript(
                    "typeof window.__codeStationSetSelection === 'function'")) as? Bool == true {
                    view.layoutSubtreeIfNeeded()
                    return
                }
                try await Task.sleep(for: .milliseconds(30))
            }
            Issue.record("Design web content did not finish loading")
        }
    }

    private let html = """
        <!doctype html><html><head><style>
        html, body { margin: 0; width: 1440px; height: 900px; overflow: hidden; }
        #target { position: absolute; left: 1100px; top: 650px; width: 200px; height: 80px; }
        </style></head><body><button id="target" onclick="window.clicks++">Toggle</button>
        <input id="field"><script>window.clicks = 0;</script></body></html>
        """

    @Test func fixedPageFitsWithoutChangingItsCSSLayoutWidth() async throws {
        let pane = Pane()
        defer { pane.close() }
        try await pane.load(html)
        #expect(pane.view.viewport.scale == 0.5)
        #expect(pane.view.convert(pane.webView.bounds, from: pane.webView)
                == CGRect(x: 0, y: 75, width: 720, height: 450))
        #expect(try await pane.webView.evaluateJavaScript("window.innerWidth") as? Int == 1440)

        pane.view.zoom(by: 2, at: CGPoint(x: 400, y: 300))
        await waitForLayout(pane.view)
        #expect(try await pane.webView.evaluateJavaScript("window.innerWidth") as? Int == 1440)
        #expect(pane.webView.pageZoom == 1)

        pane.view.frame.size = CGSize(width: 360, height: 600)
        pane.view.layoutSubtreeIfNeeded()
        #expect(pane.view.viewport.scale == 1)
        pane.view.fit()
        await waitForLayout(pane.view)
        #expect(pane.view.viewport.scale == 0.25)
        #expect(try await pane.webView.evaluateJavaScript("window.innerWidth") as? Int == 1440)
    }

    @Test func fixedPageWithoutAManifestIsMeasuredAndFitted() async throws {
        let pane = Pane(screen: nil)
        let scratch = ScratchDirectory()
        defer { pane.close() }
        try await pane.load(html, from: scratch.url)
        #expect(await layoutSettles(pane.view) { pane.view.viewport.contentSize == CGSize(width: 1440, height: 900) })
        #expect(pane.view.viewport.scale == 0.5)
        #expect(pane.view.convert(pane.webView.bounds, from: pane.webView)
                == CGRect(x: 0, y: 75, width: 720, height: 450))

        let smaller = html.replacingOccurrences(of: "1440px", with: "1000px")
            .replacingOccurrences(of: "900px", with: "700px")
            .replacingOccurrences(of: "1100px", with: "700px")
            .replacingOccurrences(of: "650px", with: "450px")
        try await pane.load(smaller, from: scratch.url)
        #expect(await layoutSettles(pane.view) { pane.view.viewport.contentSize == CGSize(width: 1000, height: 700) })
        #expect(pane.view.viewport.isFitted)
    }

    @Test func pageTallerThanItsDeclaredScreenGrowsDownwardButKeepsItsWidth() async throws {
        let pane = Pane()
        defer { pane.close() }
        try await pane.load("""
            <!doctype html><style>
            body { margin: 0; }
            main { width: 100%; height: 1400px; }
            </style><main>Long page</main>
            """)
        #expect(await layoutSettles(pane.view) { pane.view.viewport.contentSize == CGSize(width: 1440, height: 1400) })
        #expect(try await pane.webView.evaluateJavaScript("window.innerWidth") as? Int == 1440)
        #expect(try await pane.webView.evaluateJavaScript("window.innerHeight") as? Int == 1400)
    }

    @Test func zoomingOutPreservesTextSizeAndWrappingWithinTheArtboard() async throws {
        let pane = Pane()
        defer { pane.close() }
        try await pane.load("""
            <!doctype html><style>
            html, body { margin: 0; width: 1440px; height: 900px; overflow: hidden; }
            body { font: 13.5px/1.5 -apple-system, sans-serif; }
            p { width: 600px; margin: 0; }
            </style><p id="copy">Change the export conversation to generate a PDF instead
            of the Markdown file. Keep the same file naming, and make sure code blocks
            do not break across pages.</p>
            """)
        pane.view.zoom(by: 2, at: CGPoint(x: 360, y: 300))
        await waitForLayout(pane.view)
        let metrics = """
            (() => {
              const copy = document.getElementById('copy');
              return {width: window.innerWidth, height: window.innerHeight,
                textHeight: copy.getBoundingClientRect().height,
                fontSize: parseFloat(getComputedStyle(copy).fontSize)};
            })()
            """
        let original = try #require(try await pane.webView.evaluateJavaScript(metrics) as? [String: Double])
        for scale: CGFloat in [0.65, 0.17, 0.1, 4, 1] {
            pane.view.zoom(by: scale / pane.view.viewport.scale, at: CGPoint(x: 360, y: 300))
            await waitForLayout(pane.view)
            let displayed = pane.view.convert(pane.webView.bounds, from: pane.webView)
            #expect(abs(displayed.width - 1440 * scale) < 0.001)
            #expect(abs(displayed.height - 900 * scale) < 0.001)
            let zoomed = try #require(try await pane.webView.evaluateJavaScript(metrics) as? [String: Double])
            for (key, value) in original {
                let actual = try #require(zoomed[key])
                #expect(abs(actual - value) < 2, "\(key) changed at \(scale) zoom: \(original) -> \(zoomed)")
            }
        }
    }

    @Test func responsivePageFollowsThePaneWhileZoomPreservesItsLayout() async throws {
        let pane = Pane(screen: nil)
        defer { pane.close() }
        try await pane.load("<!doctype html><style>body { margin: 0 }</style><p>Responsive</p>")
        pane.view.zoom(by: 1.5, at: CGPoint(x: 360, y: 300))
        await waitForLayout(pane.view)
        #expect(try await pane.webView.evaluateJavaScript("window.innerWidth") as? Int == 720)
        pane.view.frame.size = CGSize(width: 480, height: 600)
        await waitForLayout(pane.view)
        #expect(pane.view.viewport.scale == 1.5)
        #expect(try await pane.webView.evaluateJavaScript("window.innerWidth") as? Int == 480)
    }

    @Test func viewportRelativeOverflowDoesNotKeepEnlargingTheBrowser() async throws {
        let pane = Pane(screen: nil)
        defer { pane.close() }
        try await pane.load("""
            <!doctype html><style>
            body { margin: 0; width: calc(100vw + 20px); height: calc(100vh + 20px); }
            p { margin: 0; }
            </style><p>Viewport-dependent overflow</p>
            """)
        await waitForLayout(pane.view)
        let measured = pane.view.viewport.contentSize
        await waitForLayout(pane.view)
        #expect(pane.view.viewport.contentSize == measured)
        #expect(measured.width <= 740)
        #expect(measured.height <= 620)
    }

    @Test func browserSurfaceLimitsPreserveNormalArtboardsAndBoundExtremeSizes() {
        let normal = CGSize(width: 1440, height: 900)
        #expect(DesignCanvasViewport.boundedContentSize(normal) == normal)
        for size in [CGSize(width: 100_000, height: 100_000),
                     CGSize(width: 1_000_000, height: 100),
                     CGSize(width: 100, height: 1_000_000),
                     CGSize(width: CGFloat.greatestFiniteMagnitude,
                            height: CGFloat.greatestFiniteMagnitude)] {
            let bounded = DesignCanvasViewport.boundedContentSize(size)
            #expect(bounded.width.isFinite && bounded.height.isFinite)
            #expect(bounded.width > 0 && bounded.width <= 8192)
            #expect(bounded.height > 0 && bounded.height <= 8192)
            #expect(bounded.width * bounded.height <= 16_777_216)
            #expect(abs(bounded.width / bounded.height - size.width / size.height) < 0.001)
        }
        for size in [CGSize(width: CGFloat.infinity, height: 900),
                     CGSize(width: 1440, height: CGFloat.nan),
                     CGSize(width: -1, height: 900), .zero] {
            #expect(DesignCanvasViewport.boundedContentSize(size) == .zero)
        }
    }

    @Test func dragPansWithoutClickingAndARegularClickStillWorks() async throws {
        let pane = Pane()
        defer { pane.close() }
        try await pane.load(html)
        let origin = pane.view.viewport.origin
        _ = try await pane.webView.evaluateJavaScript("""
            (() => {
              const target = document.getElementById('target');
              const mouse = (type, x, y, buttons) => target.dispatchEvent(new MouseEvent(type,
                {bubbles: true, cancelable: true, screenX: x, screenY: y, button: 0, buttons}));
              mouse('mousedown', 100, 100, 1);
              mouse('mousemove', 160, 140, 1);
              mouse('mouseup', 160, 140, 0);
              mouse('click', 160, 140, 0);
            })();
            """)
        await waitForLayout(pane.view)
        #expect(pane.view.viewport.origin == CGPoint(x: origin.x + 60, y: origin.y + 40))
        #expect(try await pane.webView.evaluateJavaScript("window.clicks") as? Int == 0)
        _ = try await pane.webView.evaluateJavaScript("document.getElementById('target').click()")
        #expect(try await pane.webView.evaluateJavaScript("window.clicks") as? Int == 1)
    }

    @Test(arguments: [Int32(-12), Int32(12)])
    func scrollAreasReceiveNativeEventsWhileOtherAreasNavigateTheCanvas(delta: Int32) async throws {
        let pane = Pane()
        defer { pane.close() }
        try await pane.load("""
            <!doctype html><style>
            html, body { margin: 0; height: 100%; overflow: hidden; }
            #dialog { position: absolute; left: 100px; top: 100px;
              width: 300px; height: 200px; overflow: auto; }
            #content { height: 1000px; }
            </style><div id="dialog"><div id="content">Long dialog</div></div>
            """)
        let receiver = ScrollReceiver(frame: pane.webView.bounds)
        pane.webView.addSubview(receiver)
        let original = pane.view.viewport
        let inside = pane.view.convert(CGPoint(x: 150, y: 150), from: pane.webView)
        let outside = pane.view.convert(CGPoint(x: 800, y: 150), from: pane.webView)

        for unit in [CGScrollEventUnit.line, .pixel] {
            let cgEvent = try #require(CGEvent(scrollWheelEvent2Source: nil, units: unit,
                                              wheelCount: 2, wheel1: delta, wheel2: 0, wheel3: 0))
            // Held keys must not change the fixture; Shift redirects line scrolling horizontally.
            cgEvent.flags = []
            let event = try #require(NSEvent(cgEvent: cgEvent))
            for bottom in [false, true] {
                _ = try await pane.webView.evaluateJavaScript(
                    "document.getElementById('dialog').scrollTop = \(bottom ? 800 : 0)")
                let count = receiver.events.count
                await pane.view.scroll(event, at: inside, over: receiver)
                #expect(receiver.events.count == count + 1)
                #expect(receiver.events.last === event)
                #expect(pane.view.viewport == original)
            }

            let count = receiver.events.count
            await pane.view.scroll(event, at: outside, over: receiver)
            #expect(receiver.events.count == count)
            if event.hasPreciseScrollingDeltas {
                #expect(pane.view.viewport.origin != original.origin)
                #expect(pane.view.viewport.scale == original.scale)
            } else {
                #expect(pane.view.viewport.scale != original.scale)
            }
            pane.view.fit()

            await pane.view.scroll(event, at: CGPoint(x: 10, y: 10), over: pane.view)
            #expect(pane.view.viewport != original)
            pane.view.fit()
        }
    }

    @Test func scrollingAtThePageTopBringsTheZoomedArtboardTopBackIntoView() async throws {
        let pane = Pane()
        defer { pane.close() }
        try await pane.load("""
            <!doctype html><style>
            body { margin: 0; height: 200vh; }
            </style><main>Long page</main>
            """)
        await waitForLayout(pane.view)
        pane.view.zoom(by: 0.6 / pane.view.viewport.scale, at: CGPoint(x: 360, y: 300))
        await waitForLayout(pane.view)
        let original = pane.view.viewport
        #expect(original.origin.y < 0)
        let receiver = ScrollReceiver(frame: pane.webView.bounds)
        pane.webView.addSubview(receiver)
        let cgEvent = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                          wheelCount: 2, wheel1: 120, wheel2: 0, wheel3: 0))
        cgEvent.flags = []
        let event = try #require(NSEvent(cgEvent: cgEvent))
        let point = CGPoint(x: 360, y: 300)

        _ = try await pane.webView.evaluateJavaScript("window.scrollTo(0, 200)")
        await pane.view.scroll(event, at: point, over: receiver)
        #expect(receiver.events.count == 1)
        #expect(pane.view.viewport == original)

        _ = try await pane.webView.evaluateJavaScript("window.scrollTo(0, 0)")
        for _ in 0..<3 {
            await pane.view.scroll(event, at: point, over: receiver)
        }
        #expect(receiver.events.count == 1)
        #expect(pane.view.viewport.origin.y >= 0)
        #expect(pane.view.viewport.scale == original.scale)
        #expect(try await pane.webView.evaluateJavaScript("window.scrollY") as? Int == 0)
    }

    @Test(arguments: ["ltr", "rtl"])
    func pageScrollEdgesReleaseTheCanvasInEachDirection(direction: String) async throws {
        let pane = Pane()
        defer { pane.close() }
        try await pane.load("""
            <!doctype html><html dir="\(direction)"><style>
            body { margin: 0; width: 200vw; height: 200vh; }
            </style><main>Wide and tall page</main></html>
            """)
        await waitForLayout(pane.view)
        let left = direction == "rtl" ? -100000 : 0
        let right = direction == "rtl" ? 0 : 100000
        for (position, deltas) in [
            ("\(left), 0", ["12, 0", "0, 12"]),
            ("\(right), 100000", ["-12, 0", "0, -12"])
        ] {
            _ = try await pane.webView.evaluateJavaScript("window.scrollTo(\(position))")
            for delta in deltas {
                #expect(try await pane.webView.evaluateJavaScript(
                    "window.__codeStationHasScrollContainer(20, 20, \(delta))") as? Bool == false)
            }
        }
        let middle = direction == "rtl" ? -100 : 100
        _ = try await pane.webView.evaluateJavaScript("window.scrollTo(\(middle), 100)")
        for delta in ["12, 0", "0, 12", "-12, 0", "0, -12", "0, 0"] {
            #expect(try await pane.webView.evaluateJavaScript(
                "window.__codeStationHasScrollContainer(20, 20, \(delta))") as? Bool == true)
        }
    }

    @Test func scrollDetectionFollowsAncestorsAxesAndLayoutChanges() async throws {
        let pane = Pane()
        defer { pane.close() }
        try await pane.load("""
            <!doctype html><style>
            html, body { margin: 0; height: 100%; overflow: hidden; }
            #outer { width: 300px; height: 200px; overflow: auto; }
            #inner { width: 600px; height: 600px; overflow: hidden; }
            </style><div id="outer"><div id="inner"><span>Nested content</span></div></div>
            """)
        for delta in ["0, 12", "12, 0", "0, 0"] {
            #expect(try await pane.webView.evaluateJavaScript(
                "window.__codeStationHasScrollContainer(20, 20, \(delta))") as? Bool == true)
        }
        _ = try await pane.webView.evaluateJavaScript("document.getElementById('outer').style.overflow = 'hidden'")
        #expect(try await pane.webView.evaluateJavaScript(
            "window.__codeStationHasScrollContainer(20, 20, 0, 12)") as? Bool == false)
        _ = try await pane.webView.evaluateJavaScript("""
            document.getElementById('outer').style.overflow = 'auto';
            document.getElementById('inner').style.height = '100px';
            """)
        #expect(try await pane.webView.evaluateJavaScript(
            "window.__codeStationHasScrollContainer(20, 20, 0, 12)") as? Bool == false)
        #expect(try await pane.webView.evaluateJavaScript(
            "window.__codeStationHasScrollContainer(20, 20, 12, 0)") as? Bool == true)
        _ = try await pane.webView.evaluateJavaScript("document.getElementById('inner').style.width = '100px'")
        #expect(try await pane.webView.evaluateJavaScript(
            "window.__codeStationHasScrollContainer(20, 20, 12, 0)") as? Bool == false)
    }

    @Test(arguments: [0.5, 0.17, 2.0])
    func selectingAnElementUsesArtboardSnapshotCoordinatesAndDoesNotPan(scale: Double) async throws {
        let pane = Pane()
        defer { pane.close() }
        pane.view.fitBottomInset = FloatingConversationLayout.minimizedCanvasGutter
        var selection: DesignElementSelection?
        pane.coordinator.onSelection = { selection = $0 }
        try await pane.load(html)
        pane.view.zoom(by: scale / pane.view.viewport.scale, at: CGPoint(x: 360, y: 300))
        await waitForLayout(pane.view)
        let viewport = pane.view.viewport
        pane.coordinator.setSelection(true, in: pane.webView)
        _ = try await pane.webView.evaluateJavaScript("""
            (() => {
              const target = document.getElementById('target');
              target.style.appearance = 'none';
              target.style.background = '#ff0000';
              target.style.color = '#ff0000';
              target.dispatchEvent(new MouseEvent('mousedown', {bubbles: true, buttons: 1, screenX: 100}));
              target.dispatchEvent(new MouseEvent('mousemove', {bubbles: true, buttons: 1, screenX: 200}));
              target.click();
            })();
            """)
        #expect(await layoutSettles(pane.view) { selection != nil })
        #expect(pane.view.viewport == viewport)
        #expect(selection?.selector == "#target")
        #expect(selection?.rect == CGRect(x: 1100, y: 650, width: 200, height: 80))
        #expect(try await pane.webView.evaluateJavaScript("window.clicks") as? Int == 0)

        let request = DesignSnapshotRequest(purpose: .selection, rect: try #require(selection).rect)
        let snapshot: NSImage? = await withCheckedContinuation { continuation in
            pane.coordinator.onSnapshot = { image, _ in continuation.resume(returning: image) }
            pane.coordinator.takeSnapshot(request, of: pane.webView)
        }
        let image = try #require(snapshot)
        #expect(image.size == CGSize(width: 200, height: 80))
        let tiff = try #require(image.tiffRepresentation)
        let bitmap = try #require(NSBitmapImageRep(data: tiff))
        let center = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?
            .usingColorSpace(.sRGB))
        #expect(center.redComponent > 0.9)
        #expect(center.greenComponent < 0.25)
        #expect(center.blueComponent < 0.25)
    }
}

import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct DesignCanvasTests {
    private func canvas(with screens: [DesignScreen]) throws -> (DesignCanvas, ScratchDirectory) {
        let scratch = ScratchDirectory()
        for screen in screens {
            try "<p>\(screen.title)</p>".write(to: scratch.url.appendingPathComponent(screen.path),
                                               atomically: true, encoding: .utf8)
        }
        let manifest = try JSONEncoder().encode(DesignManifest(screens: screens))
        try manifest.write(to: scratch.url.appendingPathComponent("design.json"))
        let canvas = DesignCanvas()
        canvas.refresh(scratch.url)
        return (canvas, scratch)
    }

    @Test func steppingWalksTheScreensInOrderAndStopsAtEitherEnd() throws {
        let screens = [DesignScreen(id: "a", title: "One", path: "a.html", width: 1440, height: 900),
                       DesignScreen(id: "b", title: "Two", path: "b.html", width: 390, height: 844),
                       DesignScreen(id: "c", title: "Three", path: "c.html")]
        let (canvas, scratch) = try canvas(with: screens)
        _ = scratch
        #expect(canvas.selectedScreen?.id == "a")
        canvas.step(by: -1)
        #expect(canvas.selectedScreen?.id == "a")
        canvas.step(by: 1)
        #expect(canvas.selectedScreen?.id == "b")
        #expect(canvas.steppedForward)
        canvas.step(by: 1)
        canvas.step(by: 1)
        #expect(canvas.selectedScreen?.id == "c")
        canvas.step(by: -1)
        #expect(canvas.selectedScreen?.id == "b")
        #expect(!canvas.steppedForward)
        canvas.select("a")
        #expect(!canvas.steppedForward)
        canvas.select("c")
        #expect(canvas.steppedForward)
    }

    @Test func aScreenKnowsItsShape() {
        #expect(DesignScreen(id: "p", title: "Phone", path: "p.html", width: 390, height: 844).isTall)
        #expect(!DesignScreen(id: "d", title: "Desk", path: "d.html", width: 1440, height: 900).isTall)
        #expect(DesignScreen(id: "u", title: "Unknown", path: "u.html").aspect == 0)
        #expect(abs(DesignScreen(id: "d", title: "Desk", path: "d.html", width: 1440, height: 900).aspect - 1.6) < 0.001)
    }
}

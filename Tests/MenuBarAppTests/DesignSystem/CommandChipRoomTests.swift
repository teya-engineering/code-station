import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// A command is shown as a run of chips. A server whose package name is longer than the
// pane once held its chip at full width, and that pushed the whole MCP servers window
// wider than its frame, clipping the list on the left and the controls on the right.
@MainActor
struct CommandChipRoomTests {
    private let longArgument = "awslabs.aws-documentation-mcp-server-with-an-even-longer-name@latest"

    private func commandRow(_ parts: [String]) -> some View {
        LabeledRow("COMMAND", width: 180) { CommandChips(parts: parts) }
    }

    @Test func aLongArgumentStaysInsideTheRoomItIsGiven() {
        let room = CGSize(width: 420, height: 1_000)
        let host = NSHostingController(rootView: commandRow(["uvx", longArgument]))
        #expect(host.sizeThatFits(in: room).width <= room.width)
    }

    @Test func partsThatDoNotFitWrapOntoAnotherLine() {
        let room = CGSize(width: 420, height: 1_000)
        let one = NSHostingController(rootView: commandRow(["uvx"])).sizeThatFits(in: room)
        let many = NSHostingController(rootView: commandRow(["uvx", "--from", longArgument, "serve"]))
            .sizeThatFits(in: room)
        #expect(many.height > one.height)
        #expect(many.width <= room.width)
    }

    @Test func aRepeatedArgumentKeepsBothChips() {
        let once = NSHostingView(rootView: CommandChips(parts: ["npx", "-y"])).fittingSize
        let twice = NSHostingView(rootView: CommandChips(parts: ["npx", "-y", "-y"])).fittingSize
        #expect(twice.width > once.width)
    }

    @Test func aChipThatDoesNotTruncateKeepsItsFullWidth() {
        let room = CGSize(width: 120, height: 1_000)
        let host = NSHostingController(rootView: MonoChip(text: longArgument, size: Typography.Size.body))
        #expect(host.sizeThatFits(in: room).width > room.width)
    }

    @Test func aTruncatingChipThatFitsKeepsItsFullWidth() {
        let room = CGSize(width: 1_000, height: 1_000)
        let plain = NSHostingController(rootView: MonoChip(text: "uvx", size: Typography.Size.body))
            .sizeThatFits(in: room)
        let truncating = NSHostingController(rootView: MonoChip(text: "uvx", size: Typography.Size.body, truncates: true))
            .sizeThatFits(in: room)
        #expect(truncating == plain)
    }
}

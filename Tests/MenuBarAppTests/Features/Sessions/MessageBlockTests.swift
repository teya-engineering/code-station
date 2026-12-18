import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// A turn arrives as separate text and tool events and is stored as two flat lists, so
// the only thing that says what came first is the offset stamped on each call.
struct MessageBlockTests {

    private func tool(_ id: String, at offset: Int?) -> ToolUse {
        ToolUse(id: id, name: "Bash", input: "{}", result: "ok", textOffset: offset)
    }

    private func prose(_ block: MessageBlock) -> String? {
        guard case .prose(_, let text, _) = block else { return nil }
        return text
    }

    private func toolIDs(_ block: MessageBlock) -> [String]? {
        guard case .tools(_, let tools) = block else { return nil }
        return tools.map(\.id)
    }

    private func thought(_ block: MessageBlock) -> String? {
        guard case .thinking(_, let text, _) = block else { return nil }
        return text
    }

    private func segment(_ text: String, at textOffset: Int, tool toolOffset: Int) -> ThinkingSegment {
        var segment = ThinkingSegment(text: text)
        segment.textOffset = textOffset
        segment.toolOffset = toolOffset
        return segment
    }

    @Test func aThoughtCarriesTheTimeItArrived() {
        let arrived = Date(timeIntervalSince1970: 1_800_000_000)
        var thought = segment("Hmm", at: 0, tool: 0)
        thought.date = arrived
        let message = ChatMessage(role: .assistant, text: "", thinking: [thought])
        guard case .thinking(_, _, let date)? = message.blocks.first else {
            Issue.record("expected a thought"); return
        }
        #expect(date == arrived)
    }

    @Test func eachStretchOfTextCarriesTheTimeItArrived() {
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        let second = first.addingTimeInterval(30)
        let text = "Looking now.\n\nFound it."
        var message = ChatMessage(role: .assistant, text: text, tools: [tool("a", at: 12)])
        message.textMarks = [TextMark(offset: 0, date: first), TextMark(offset: 14, date: second)]
        let dates = message.blocks.compactMap { block -> Date? in
            guard case .prose(_, _, let date) = block else { return nil }
            return date
        }
        #expect(dates == [first, second])
    }

    // Text saved before it was dated was written after the calls above it finished.
    @Test func undatedTextTakesTheTimeTheCallsAboveItFinished() {
        let opened = Date(timeIntervalSince1970: 1_800_000_000)
        var call = tool("a", at: 12)
        call.finishedAt = opened.addingTimeInterval(9)
        let message = ChatMessage(role: .assistant, text: "Looking now.\n\nFound it.",
                                  tools: [call], date: opened)
        let dates = message.blocks.compactMap { block -> Date? in
            guard case .prose(_, _, let date) = block else { return nil }
            return date
        }
        #expect(dates == [opened, opened.addingTimeInterval(9)])
    }

    @Test func aThoughtSavedBeforeThoughtsWereDatedStillReads() throws {
        let saved = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","text":"Hmm","textOffset":0,"toolOffset":0}"#
        let thought = try JSONDecoder().decode(ThinkingSegment.self, from: Data(saved.utf8))
        #expect(thought.text == "Hmm")
        #expect(thought.date == nil)
    }

    @Test func putsACallMadeAfterSpeakingBelowTheWords() {
        let message = ChatMessage(role: .assistant,
                                  text: "Looking now.\n\nFound it.",
                                  tools: [tool("a", at: 12)])
        let blocks = message.blocks

        #expect(blocks.count == 3)
        #expect(prose(blocks[0]) == "Looking now.")
        #expect(toolIDs(blocks[1]) == ["a"])
        #expect(prose(blocks[2]) == "\n\nFound it.")
    }

    @Test func keepsACallMadeBeforeAnythingWasSaidOnTop() {
        let message = ChatMessage(role: .assistant,
                                  text: "Done.",
                                  tools: [tool("a", at: 0)])
        let blocks = message.blocks

        #expect(toolIDs(blocks[0]) == ["a"])
        #expect(prose(blocks[1]) == "Done.")
    }

    // Calls the model made in one go share an offset, and reading them as one spine is
    // what tells a round of parallel work from a sequence of separate steps.
    @Test func groupsCallsMadeAtTheSamePointIntoOneRound() {
        let message = ChatMessage(role: .assistant,
                                  text: "Checking.\n\nAnd again.",
                                  tools: [tool("a", at: 9), tool("b", at: 9), tool("c", at: 21)])
        let blocks = message.blocks

        #expect(blocks.map(toolIDs) == [nil, ["a", "b"], nil, ["c"]])
        #expect(prose(blocks[0]) == "Checking.")
        #expect(prose(blocks[2]) == "\n\nAnd again.")
    }

    @Test func endsWithTheCallsWhenTheTurnSaidNothingAfterThem() {
        let message = ChatMessage(role: .assistant,
                                  text: "On it.",
                                  tools: [tool("a", at: 6)])
        let blocks = message.blocks

        #expect(blocks.count == 2)
        #expect(prose(blocks[0]) == "On it.")
        #expect(toolIDs(blocks[1]) == ["a"])
    }

    @Test func readsAConversationSavedWithoutOffsetsTheWayItAlwaysLooked() {
        let message = ChatMessage(role: .assistant,
                                  text: "All done.",
                                  tools: [tool("a", at: nil), tool("b", at: nil)])
        let blocks = message.blocks

        #expect(toolIDs(blocks[0]) == ["a", "b"])
        #expect(prose(blocks[1]) == "All done.")
    }

    // An offset is a count of characters, and text the app never rewrites can still be
    // shorter than a stale offset if a conversation was edited on disk.
    @Test func survivesAnOffsetPastTheEndOfTheText() {
        let message = ChatMessage(role: .assistant, text: "Hi", tools: [tool("a", at: 99)])
        let blocks = message.blocks

        #expect(prose(blocks[0]) == "Hi")
        #expect(toolIDs(blocks[1]) == ["a"])
    }

    // Offsets count characters, not bytes, so text the pointer has to step over must be
    // measured the same way it was stamped.
    @Test func countsCharactersRatherThanBytes() {
        let spoken = "🇵🇹 já"
        let message = ChatMessage(role: .assistant,
                                  text: spoken + "\n\nrest",
                                  tools: [tool("a", at: spoken.count)])

        #expect(prose(message.blocks[0]) == spoken)
        #expect(prose(message.blocks[2]) == "\n\nrest")
    }

    @Test func hasNothingToDrawForAnEmptyTurn() {
        #expect(ChatMessage(role: .assistant).blocks.isEmpty)
    }

    // MARK: - Thinking

    @Test func putsAThoughtBeforeTheCallsItLedTo() {
        var message = ChatMessage(role: .assistant, text: "Done.", tools: [tool("a", at: 0)])
        message.thinking = [segment("Need to check the file first.", at: 0, tool: 0)]
        let blocks = message.blocks

        #expect(thought(blocks[0]) == "Need to check the file first.")
        #expect(toolIDs(blocks[1]) == ["a"])
        #expect(prose(blocks[2]) == "Done.")
    }

    @Test func putsAThoughtWhereItHappenedBetweenWords() {
        var message = ChatMessage(role: .assistant, text: "Looking.\n\nFound it.")
        message.thinking = [segment("That test is flaky.", at: 8, tool: 0)]
        let blocks = message.blocks

        #expect(prose(blocks[0]) == "Looking.")
        #expect(thought(blocks[1]) == "That test is flaky.")
        #expect(prose(blocks[2]) == "\n\nFound it.")
    }

    // A turn that spoke no words leaves every offset at zero, so only the call count
    // says whether a thought came before or after the work.
    @Test func keepsThoughtsAndSilentRoundsInArrivalOrder() {
        var message = ChatMessage(role: .assistant, text: "",
                                  tools: [tool("a", at: 0), tool("b", at: 0)])
        message.thinking = [segment("first", at: 0, tool: 0),
                            segment("second", at: 0, tool: 1)]
        let blocks = message.blocks

        #expect(thought(blocks[0]) == "first")
        #expect(toolIDs(blocks[1]) == ["a"])
        #expect(thought(blocks[2]) == "second")
        #expect(toolIDs(blocks[3]) == ["b"])
    }

    @Test func endsWithAThoughtTheTurnNeverSpokeAfter() {
        var message = ChatMessage(role: .assistant, text: "On it.")
        message.thinking = [segment("Nothing more to do.", at: 6, tool: 0)]
        let blocks = message.blocks

        #expect(prose(blocks[0]) == "On it.")
        #expect(thought(blocks[1]) == "Nothing more to do.")
    }

    @Test func givesEveryBlockItsOwnIdentity() {
        let message = ChatMessage(role: .assistant,
                                  text: "one\n\ntwo",
                                  tools: [tool("a", at: 3), tool("b", at: 8)])
        let ids = message.blocks.map(\.id)

        #expect(Set(ids).count == ids.count)
    }
}

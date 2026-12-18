import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// How a consultation with Claude Code's advisor reads off the stream, and which model a
// turn that consulted one is reported under. The lines are cut down from a recorded
// headless run to the fields the parser reads, with ids replaced by placeholders.
struct ClaudeAdvisorTests {
    private static let call = #"{"type":"assistant","parent_tool_use_id":null,"message":{"model":"claude-sonnet-5-5","content":[{"type":"server_tool_use","id":"srvtoolu_1","name":"advisor","input":{}}]}}"#
    private static let redacted = #"{"type":"assistant","parent_tool_use_id":null,"message":{"model":"claude-sonnet-5-5","content":[{"type":"advisor_tool_result","tool_use_id":"srvtoolu_1","content":{"type":"advisor_redacted_result","encrypted_content":"opaque"}}]}}"#

    private func advisorResult(_ content: String, line: String = "assistant") -> [StreamEvent] {
        let wrapped = line == "assistant"
            ? #"{"type":"assistant","message":{"model":"claude-sonnet-5-5","content":[{"type":"advisor_tool_result","tool_use_id":"srvtoolu_1","content":"# + content + "}]}}"
            : #"{"type":"user","message":{"content":[{"type":"advisor_tool_result","tool_use_id":"srvtoolu_1","content":"# + content + "}]}}"
        return StreamEvent.parse(wrapped)
    }

    private func result(of events: [StreamEvent]) -> (output: String, isError: Bool)? {
        for event in events {
            if case .toolResult(let id, let output, let isError, _) = event, id == "srvtoolu_1" {
                return (output, isError)
            }
        }
        return nil
    }

    @Test func aConsultationIsACallNamedAdvisor() throws {
        let events = StreamEvent.parse(Self.call)
        let tool = try #require(events.compactMap { event -> ToolUse? in
            if case .toolUse(let tool) = event { return tool }
            return nil
        }.first)
        #expect(tool.id == "srvtoolu_1")
        #expect(tool.isAdvisor)
        #expect(tool.parentID == nil)
    }

    @Test func otherServerToolsAreNotCalls() {
        let line = #"{"type":"assistant","message":{"content":[{"type":"server_tool_use","id":"srvtoolu_2","name":"web_search","input":{}}]}}"#
        #expect(StreamEvent.parse(line).allSatisfy { event in
            if case .toolUse = event { return false }
            return true
        })
    }

    @Test func redactedGuidanceIsReviewedWithNothingToShow() throws {
        let answer = try #require(result(of: StreamEvent.parse(Self.redacted)))
        #expect(answer.output == "")
        #expect(!answer.isError)
        let tool = ToolUse(id: "srvtoolu_1", name: ToolUse.advisorName, input: "{}", result: answer.output)
        #expect(tool.advisorOutcome == .reviewed(guidance: nil))
    }

    @Test func readableGuidanceIsKept() throws {
        let answer = try #require(result(of: advisorResult(
            #"{"type":"advisor_result","text":"Check the retry path first."}"#)))
        #expect(answer.output == "Check the retry path first.")
        let tool = ToolUse(id: "srvtoolu_1", name: ToolUse.advisorName, input: "{}", result: answer.output)
        #expect(tool.advisorOutcome == .reviewed(guidance: "Check the retry path first."))
    }

    @Test func anErrorIsUnavailableButNotAFailedCall() throws {
        let answer = try #require(result(of: advisorResult(
            #"{"type":"advisor_tool_result_error","error_code":"overloaded"}"#)))
        #expect(!answer.isError)
        let tool = ToolUse(id: "srvtoolu_1", name: ToolUse.advisorName, input: "{}", result: answer.output)
        #expect(tool.advisorOutcome == .unavailable)
    }

    @Test func aResultOnAUserLineIsRead() throws {
        let answer = try #require(result(of: advisorResult(
            #"[{"type":"text","text":"Keep the change small."}]"#, line: "user")))
        #expect(answer.output == "Keep the change small.")
    }

    @Test func anUnknownShapeGivesNoResult() {
        #expect(result(of: advisorResult("42")) == nil)
    }

    @Test func aConsultationTakesNoSnapshot() {
        #expect(!TreeSnapshots.measures(ToolUse.advisorName))
    }

    // MARK: - The turn's model

    private func usage(of lines: [String]) -> TurnUsage? {
        let parser = AgentStreamParser(agent: .claudeCode)
        var found: TurnUsage?
        for line in lines {
            for event in parser.parse(line) {
                if case .usage(let usage) = event { found = usage }
            }
        }
        return found
    }

    private static let initSonnet = #"{"type":"system","subtype":"init","session_id":"session-1","model":"claude-sonnet-5-5"}"#
    private static let speaksSonnet = #"{"type":"assistant","parent_tool_use_id":null,"message":{"model":"claude-sonnet-5-5","content":[{"type":"text","text":"Done"}]}}"#

    private static func result(_ models: [String: Int]) -> String {
        let entries = models.map { name, output in
            #""\#(name)":{"outputTokens":\#(output),"contextWindow":200000}"#
        }.joined(separator: ",")
        return #"{"type":"result","is_error":false,"result":"Done","usage":{"input_tokens":10,"output_tokens":5},"modelUsage":{\#(entries)}}"#
    }

    @Test func anAdvisorWithMoreOutputDoesNotWinTheTurn() throws {
        let usage = try #require(usage(of: [
            Self.initSonnet, Self.call, Self.redacted, Self.speaksSonnet,
            Self.result(["claude-sonnet-5-5": 266, "claude-opus-5-5": 789]),
        ]))
        #expect(usage.model == "claude-sonnet-5-5")
    }

    @Test func aSubagentWithMoreOutputDoesNotWinTheTurn() throws {
        let subagent = #"{"type":"assistant","parent_tool_use_id":"toolu_9","message":{"model":"claude-haiku-5-5","content":[{"type":"text","text":"Looking"}]}}"#
        let usage = try #require(usage(of: [
            Self.initSonnet, subagent, Self.speaksSonnet,
            Self.result(["claude-sonnet-5-5": 10, "claude-haiku-5-5": 5000]),
        ]))
        #expect(usage.model == "claude-sonnet-5-5")
    }

    @Test func theModelATurnEndedOnIsTheOneReported() throws {
        let speaksOpus = #"{"type":"assistant","parent_tool_use_id":null,"message":{"model":"claude-opus-5-5","content":[{"type":"text","text":"Done"}]}}"#
        let usage = try #require(usage(of: [
            Self.initSonnet, Self.speaksSonnet, speaksOpus,
            Self.result(["claude-sonnet-5-5": 900, "claude-opus-5-5": 10]),
        ]))
        #expect(usage.model == "claude-opus-5-5")
    }

    @Test func theOpeningModelIsUsedWhenNothingElseNamedOne() throws {
        let usage = try #require(usage(of: [
            Self.initSonnet,
            Self.result(["claude-sonnet-5-5": 1, "claude-opus-5-5": 50]),
        ]))
        #expect(usage.model == "claude-sonnet-5-5")
    }

    @Test func aWindowVariantKeyStillMatches() throws {
        let speaks = #"{"type":"assistant","parent_tool_use_id":null,"message":{"model":"claude-opus-5-5","content":[{"type":"text","text":"Done"}]}}"#
        let usage = try #require(usage(of: [
            speaks,
            Self.result(["claude-opus-5-5[1m]": 3, "claude-fable-5-2": 400]),
        ]))
        #expect(usage.model == "claude-opus-5-5[1m]")
        #expect(usage.contextWindow == 200000)
    }

    @Test func eachTurnInOneStreamIsReportedUnderItsOwnModel() throws {
        let parser = AgentStreamParser(agent: .claudeCode)
        var reported: [String?] = []
        let speaksOpus = #"{"type":"assistant","parent_tool_use_id":null,"message":{"model":"claude-opus-5-5","content":[{"type":"text","text":"Again"}]}}"#
        let lines = [
            Self.initSonnet, Self.speaksSonnet,
            Self.result(["claude-sonnet-5-5": 1, "claude-opus-5-5": 50]),
            speaksOpus,
            Self.result(["claude-sonnet-5-5": 900, "claude-opus-5-5": 2]),
        ]
        for line in lines {
            for event in parser.parse(line) {
                if case .usage(let usage) = event { reported.append(usage.model) }
            }
        }
        #expect(reported == ["claude-sonnet-5-5", "claude-opus-5-5"])
    }
}

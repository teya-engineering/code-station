import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// How a case that is not being worked on reads: which ending it is, what its card says,
// what the conversation's tab says and where the one main action is.
@MainActor
struct TroubleshootEndingTests {
    private typealias Run = TroubleshootEnding.Run
    private typealias Standing = TroubleshootTrack.Standing

    private func reply(_ text: String) -> ChatMessage { ChatMessage(role: .assistant, text: text) }

    private func lead(_ id: String, _ state: String) -> String {
        "```lead\n{\"id\":\"\(id)\",\"title\":\"\(id)\",\"state\":\"\(state)\"}\n```"
    }

    private static let diagnosis = """
        ```diagnosis
        {"cause":"The pool runs dry.",
         "ruled_out":[{"title":"A slow database","why":"Query times did not move."}],
         "next_steps":[{"title":"Roll back to 2.40.3"},{"title":"Move the call","fix":true}],
         "confidence":"high"}
        ```
        """

    private var undiagnosed: [ChatMessage] {
        [reply(lead("pool", "supported") + "\n\n" + lead("ledger", "checking") + "\n\n" + lead("db", "ruled_out")),
         reply("The pool running dry explains the 500s.\n\nI could not finish: the trace search timed out.")]
    }

    private var diagnosed: [ChatMessage] { undiagnosed + [reply("Found it.\n\n" + Self.diagnosis)] }

    private func ending(_ run: Run, _ messages: [ChatMessage], read: Bool = false) -> TroubleshootEnding? {
        TroubleshootEnding.read(run, found: TroubleshootCase.read(messages), messages: messages,
                                took: 401, read: read)
    }

    // MARK: Which ending

    @Test func thereIsNoEndingBeforeTheBriefOrWhileTheAgentWorks() {
        #expect(ending(Run(), undiagnosed) == nil)
        #expect(ending(Run(sent: true, busy: true), undiagnosed) == nil)
        // A diagnosis written mid-turn is not an ending until the turn is over.
        #expect(ending(Run(sent: true, busy: true), diagnosed) == nil)
    }

    @Test func aTurnThatEndsWithoutADiagnosisQuotesItsReply() throws {
        let messages = undiagnosed
        let ending = try #require(ending(Run(sent: true, lasted: 254), messages))

        #expect(ending.kind == .reply)
        #expect(ending.title == "The agent stopped without a diagnosis")
        // The quote runs on as one paragraph, and leaves out the blocks the board draws.
        #expect(ending.said == "The pool running dry explains the 500s. I could not finish: the trace search timed out.")
        #expect(ending.replyID == messages.last?.id)
        #expect(ending.detail() == "After 4m 14s, with 0 pieces of evidence")
        #expect(ending.leads == .init(supported: 1, open: 1, ruledOut: 1))
        #expect(ending.action == .resume)
        #expect(ending.quiet == .wholeReply)
        #expect(ending.tone == .needsYou)
    }

    @Test func aReplyThatIsOnlyBlocksLeavesANoteInPlaceOfAQuote() throws {
        let messages = [reply(lead("pool", "checking"))]
        let ending = try #require(ending(Run(sent: true), messages))

        #expect(ending.kind == .reply)
        #expect(ending.said == nil)
        #expect(ending.note?.hasPrefix("It left no reply.") == true)
        // There is no reply to scroll to, so the quiet action only opens the conversation.
        #expect(ending.quiet == .conversation)
        #expect(ending.detail() == "With 0 pieces of evidence")
    }

    @Test func theProseOfAReplyLeavesItsBlocksOut() {
        let text = "First line.\n\n```chart\n{\"kind\":\"line\"}\n```\n\n  Second line.  \n```lead\n{}\n```"
        #expect(TroubleshootEnding.prose(of: text) == "First line. Second line.")
        #expect(TroubleshootEnding.prose(of: "```lead\n{}\n```") == nil)
    }

    @Test func aStopThePersonMadeIsSaidQuietly() throws {
        let ending = try #require(ending(Run(sent: true, stoppedByPerson: true, lasted: 254), undiagnosed))

        #expect(ending.kind == .stoppedByYou)
        #expect(ending.title == "You stopped the investigation")
        #expect(ending.detail() == "At 4m 14s, with 0 pieces of evidence")
        #expect(ending.said == nil)
        #expect(ending.note != nil)
        #expect(ending.action == .resume)
        #expect(ending.quiet == .askSomething)
        #expect(ending.tone == .quiet)
    }

    @Test func aRunThatBrokeShowsItsError() throws {
        let failure = "Claude Code: usage limit reached. It resets at 15:00."
        // A run the person stopped and that then failed is a failure: the error is what
        // has to be read.
        let ending = try #require(ending(Run(sent: true, failure: failure, stoppedByPerson: true, lasted: 182),
                                         undiagnosed))

        #expect(ending.kind == .failed)
        #expect(ending.title == "The run ended with an error")
        #expect(ending.said == failure)
        #expect(ending.action == .retry)
        #expect(ending.action.title == "Try again")
        #expect(ending.quiet == .conversation)
        #expect(ending.tone == .failed)
    }

    @Test func aQuestionIsAnEndingEvenThoughItsTurnIsAlive() throws {
        let asked = TroubleshootEnding.Asked(words: "Which one should I check first?", at: Date(timeIntervalSince1970: 100))
        let ending = try #require(ending(Run(sent: true, busy: true, asked: asked), undiagnosed))

        #expect(ending.kind == .question)
        #expect(ending.title == "The agent has a question")
        #expect(ending.said == "Which one should I check first?")
        #expect(ending.detail(waited: "2m 51s") == "It has waited 2m 51s for your answer")
        #expect(ending.action == .answer)
        #expect(ending.quiet == nil)

        // A call the agent asks leave to make is worded as that, not as a question.
        let leave = TroubleshootEnding.Asked(words: "Bash: curl grafana", isQuestion: false, at: .now)
        #expect(self.ending(Run(sent: true, busy: true, asked: leave), undiagnosed)?.title
                == "The agent needs your go-ahead")
        // It outranks a diagnosis, since a turn is being held open for the answer.
        #expect(self.ending(Run(sent: true, busy: true, asked: asked), diagnosed)?.kind == .question)
    }

    @Test func aDiagnosisIsTheEndingHoweverTheLastTurnWent() throws {
        let ending = try #require(ending(Run(sent: true), diagnosed))

        #expect(ending.kind == .found)
        #expect(ending.title == "The diagnosis is ready")
        #expect(ending.diagnosis?.cause == "The pool runs dry.")
        #expect(ending.detail() == "Found in 6m 41s, from 0 pieces of evidence")
        #expect(ending.nextSteps?.count == "2 next steps")
        #expect(ending.nextSteps?.first == "Roll back to 2.40.3")
        // The lead the agent ruled out on the way counts beside the one the diagnosis names.
        #expect(ending.ruledOut == 2)
        #expect(ending.action == .readDiagnosis)
        #expect(ending.quiet == .followUp)
        #expect(ending.symbol == nil)

        // A follow-up that was stopped or broke leaves the report as the thing to read.
        #expect(self.ending(Run(sent: true, stoppedByPerson: true), diagnosed)?.kind == .found)
        #expect(self.ending(Run(sent: true, failure: "boom"), diagnosed)?.kind == .found)
    }

    @Test func aNewEndingIsToldFromTheSameOneReadAgain() throws {
        let messages = diagnosed
        let first = try #require(ending(Run(sent: true), messages))
        let again = try #require(ending(Run(sent: true, lasted: 12), messages))
        #expect(first.arrival == again.arrival)

        // Opening the report, and a diagnosis written later, each make it a new card.
        #expect(ending(Run(sent: true), messages, read: true)?.arrival != first.arrival)
        var later = reply(Self.diagnosis)
        later.date = messages[2].date.addingTimeInterval(60)
        #expect(ending(Run(sent: true), messages + [later])?.arrival != first.arrival)

        let open = undiagnosed
        #expect(ending(Run(sent: true, stoppedByPerson: true), open)?.arrival
                != ending(Run(sent: true), open)?.arrival)
    }

    // MARK: Read

    @Test func aReportIsReadOnceItHasBeenOpenedAndUnreadWhenANewerOneLands() {
        let written = Date(timeIntervalSince1970: 1_000)
        #expect(!TroubleshootEnding.isRead(diagnosedAt: nil, opened: written, handedOffAt: nil))
        #expect(!TroubleshootEnding.isRead(diagnosedAt: written, opened: nil, handedOffAt: nil))
        #expect(TroubleshootEnding.isRead(diagnosedAt: written, opened: written, handedOffAt: nil))
        // A second diagnosis after a follow-up has not been read.
        #expect(!TroubleshootEnding.isRead(diagnosedAt: written.addingTimeInterval(60), opened: written,
                                           handedOffAt: nil))
        // The fix is drafted from the report, so a case handed off has been read.
        #expect(TroubleshootEnding.isRead(diagnosedAt: written, opened: nil,
                                          handedOffAt: written.addingTimeInterval(30)))
        #expect(TroubleshootEnding.sidebarLine(read: false) == "Diagnosis ready")
        #expect(TroubleshootEnding.sidebarLine(read: true) == "Diagnosed")
    }

    // MARK: The tab

    @Test func theTabNamesTheStateAndNeverSaysDone() throws {
        func line(_ run: Run, _ messages: [ChatMessage]) -> FloatingConversationLayout.RestingLine? {
            TroubleshootEnding.tabLine(ending(run, messages), failed: run.failure != nil)
        }
        let asked = TroubleshootEnding.Asked(words: "Which one?", at: .now)

        #expect(line(Run(sent: true), diagnosed) == .init(words: "Diagnosed. Ask a follow-up"))
        #expect(line(Run(sent: true), undiagnosed) == .init(words: "Stopped without a diagnosis", tone: .needsYou))
        #expect(line(Run(sent: true, busy: true, asked: asked), undiagnosed)
                == .init(words: "Needs you", tone: .needsYou))
        #expect(line(Run(sent: true, stoppedByPerson: true), undiagnosed) == .init(words: "Stopped by you"))
        #expect(line(Run(sent: true, failure: "boom"), undiagnosed)
                == .init(words: "Ended with an error", tone: .failed))
        // The tab is where the conversation that broke lives, so it says so over a diagnosis.
        #expect(line(Run(sent: true, failure: "boom"), diagnosed)
                == .init(words: "Ended with an error", tone: .failed))
        // A working turn speaks for itself.
        #expect(line(Run(sent: true, busy: true), diagnosed) == nil)

        let endings = [Run(sent: true), Run(sent: true, stoppedByPerson: true), Run(sent: true, failure: "boom")]
        for run in endings {
            for messages in [diagnosed, undiagnosed] {
                let words = try #require(line(run, messages)).words
                #expect(!words.contains("Done"))
                #expect(FloatingConversationLayout.minimizedLine(.idle, word: "Brewing", waited: nil,
                                                                 resting: line(run, messages)) == words)
            }
        }
    }

    // MARK: The band

    @Test func theBandLeavesTheMainActionToACardInView() throws {
        func actions(_ standing: Standing, _ step: TroubleshootStep, _ ending: TroubleshootEnding?,
                     inView: Bool = true) -> [TroubleshootTrackBand.Action] {
            TroubleshootTrackBand.actions(standing, step: step, ending: ending, cardInView: inView)
        }
        let found = try #require(ending(Run(sent: true), diagnosed))
        let done = Standing(sent: true, diagnosed: true)

        // One main action on screen: the card's while it is in view.
        #expect(actions(done, .investigation, found) == [])
        // Scrolled away, or on another step, the band takes it.
        #expect(actions(done, .investigation, found, inView: false) == [.readDiagnosis])
        #expect(actions(done, .brief, found) == [.readDiagnosis])
        // Folded to its row after the first read, the band has the button again.
        let read = try #require(ending(Run(sent: true), diagnosed, read: true))
        #expect(actions(Standing(sent: true, diagnosed: true, read: true), .investigation, read) == [.readDiagnosis])
        // On the report the next thing is the fix.
        #expect(actions(done, .diagnosis, found) == [.fix])
        #expect(actions(Standing(sent: true, diagnosed: true, read: true, handedOff: true), .diagnosis, read)
                == [.openChat])
    }

    @Test func theBandOffersTheWayOnForEveryOtherEnding() throws {
        func actions(_ standing: Standing, _ ending: TroubleshootEnding?, inView: Bool) -> [TroubleshootTrackBand.Action] {
            TroubleshootTrackBand.actions(standing, step: .investigation, ending: ending, cardInView: inView)
        }
        let stopped = Standing(sent: true)
        let reply = try #require(ending(Run(sent: true), undiagnosed))
        let failed = try #require(ending(Run(sent: true, failure: "boom"), undiagnosed))
        let asked = TroubleshootEnding.Asked(words: "Which one?", at: .now)
        let question = try #require(ending(Run(sent: true, busy: true, asked: asked), undiagnosed))
        let asking = Standing(sent: true, busy: true, asking: true)

        #expect(actions(stopped, reply, inView: true) == [])
        #expect(actions(stopped, reply, inView: false) == [.resume])
        #expect(actions(stopped, failed, inView: false) == [.retry])
        // A question holds its turn open, so the turn can still be stopped.
        #expect(actions(asking, question, inView: true) == [.stop])
        #expect(actions(asking, question, inView: false) == [.stop, .answer])
        // While the agent works there is no card, and nothing but Stop.
        #expect(actions(Standing(sent: true, busy: true), nil, inView: true) == [.stop])
        // A follow-up after a diagnosis keeps the way to the report.
        #expect(actions(Standing(sent: true, busy: true, diagnosed: true, read: true), nil, inView: true)
                == [.stop, .readDiagnosis])
        // Nothing is offered before the brief is sent.
        #expect(actions(Standing(), nil, inView: true) == [])
    }

    // MARK: Where the card stands

    private let foundArrival = TroubleshootEnding.Arrival(kind: .found, read: false, stamp: nil)
    private let readArrival = TroubleshootEnding.Arrival(kind: .found, read: true, stamp: nil)
    private let replyArrival = TroubleshootEnding.Arrival(kind: .reply, read: false, stamp: nil)

    @Test func aFreshEndingLandsOnceInFrontOfAReaderAtTheTop() {
        var place = TroubleshootEndingPlace()

        #expect(place.arrived(foundArrival, replacing: nil, fresh: true) == false)
        let first = place.landing
        #expect(first != nil)
        #expect(!place.away)

        // Folding to the row once the report is read is not a second landing.
        #expect(place.arrived(readArrival, replacing: foundArrival, fresh: true) == false)
        #expect(place.landing == nil)

        // Each new landing is told from the last, so it is played again.
        _ = place.arrived(replyArrival, replacing: readArrival, fresh: true)
        #expect(place.landing != nil)
        #expect(place.landing != first)
    }

    @Test func anEndingThatWasAlreadyThereIsSimplyShown() {
        var place = TroubleshootEndingPlace()

        #expect(place.arrived(foundArrival, replacing: nil, fresh: false) == false)
        #expect(place.landing == nil)
        #expect(!place.held)
    }

    @Test func aCardThatArrivesFurtherDownWaitsUntilTheReaderIsBack() {
        var place = TroubleshootEndingPlace()
        place.follow(offset: 420, height: 0)

        // The reader is told, and the board keeps its shape: the card takes no room yet.
        #expect(place.arrived(foundArrival, replacing: nil, fresh: true) == true)
        #expect(place.held)
        #expect(place.pinned == 0)
        #expect(place.away)
        #expect(place.landing == nil)

        place.follow(offset: 180, height: 0)
        #expect(place.held)

        place.follow(offset: 0, height: 0)
        #expect(!place.held)
        #expect(place.pinned == nil)
        #expect(place.landing != nil)
        #expect(!place.away)
    }

    @Test func aCardsRoomHoldsStillWhileTheReaderIsFurtherDown() {
        var place = TroubleshootEndingPlace()
        _ = place.arrived(replyArrival, replacing: nil, fresh: false)
        place.follow(offset: 0, height: 210)
        #expect(place.pinned == nil)

        place.follow(offset: 300, height: 210)
        #expect(place.pinned == 210)

        // Another ending takes the card's place where it stands, and the reader is told.
        #expect(place.arrived(foundArrival, replacing: replyArrival, fresh: true) == true)
        #expect(!place.held)
        #expect(place.pinned == 210)

        // Folding to the row once the report is read is nothing new to tell.
        #expect(place.arrived(readArrival, replacing: foundArrival, fresh: false) == false)
        #expect(place.pinned == 210)

        // An ending that goes away leaves nothing waiting.
        #expect(place.arrived(nil, replacing: readArrival, fresh: false) == false)
        #expect(!place.held)

        place.follow(offset: 12, height: 210)
        #expect(place.pinned == nil)
    }

    @Test func theCardIsAwayOnceItIsScrolledOutOfSight() {
        var place = TroubleshootEndingPlace()
        _ = place.arrived(foundArrival, replacing: nil, fresh: false)

        place.follow(offset: 0, height: 210)
        #expect(!place.away)
        place.follow(offset: 120, height: 210)
        #expect(!place.away)
        place.follow(offset: 200, height: 210)
        #expect(place.away)
        place.follow(offset: 40, height: 210)
        #expect(!place.away)

        // No card, nothing to be away.
        var empty = TroubleshootEndingPlace()
        empty.follow(offset: 500, height: 0)
        #expect(!empty.away)
    }

    // MARK: The pointer in the conversation

    @Test func theDiagnosisInTheConversationSaysWhatTheReportHolds() throws {
        let body = Self.diagnosis.split(separator: "\n").dropFirst().dropLast().joined(separator: "\n")
        let spec = try #require(TroubleshootDiagnosisSpec.parse(body))
        #expect(TranscriptDiagnosisBlock.holds(spec) == "2 next steps, 1 ruled out, how sure: high")

        let bare = try #require(TroubleshootDiagnosisSpec.parse(#"{"cause":"The pool runs dry."}"#))
        #expect(TranscriptDiagnosisBlock.holds(bare) == nil)
    }
}

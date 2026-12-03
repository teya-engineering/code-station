import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class SessionComposerStore {
    private var drafts: [UUID: Draft] = [:]
    private var briefs: [UUID: TroubleshootBrief] = [:]
    @ObservationIgnored private var walks: [UUID: PromptWalk] = [:]
    private var insertions: [UUID: PromptInsertion] = [:]
    private var focusRequests: [UUID: UUID] = [:]
    private var flights: [UUID: PromptFlight] = [:]
    private var landings: [UUID: Int] = [:]

    struct PromptInsertion {
        let name: String
        let previous: Draft
        // The words are washed where they land, for a pick that has no flight to show
        // where they came from.
        var washes = false
    }

    // A prompt on its way from the shortcut list or the button to the message box. Its
    // text is only inserted when it lands, so the words arrive where the chip does.
    struct PromptFlight: Identifiable, Equatable {
        let id = UUID()
        let shortcut: Shortcut
        // Where it starts, in the window, measured from the top.
        let from: CGRect
    }

    func insertion(_ sessionID: UUID) -> PromptInsertion? { insertions[sessionID] }
    func focusRequest(_ sessionID: UUID) -> UUID? { focusRequests[sessionID] }
    func flight(_ sessionID: UUID) -> PromptFlight? { flights[sessionID] }
    // Counts every prompt inserted, so the message box can play its rings once for each.
    func landing(_ sessionID: UUID) -> Int? { landings[sessionID] }

    // A second prompt sent while one is still in the air lands the first at once, so
    // both texts arrive and in the order they were chosen.
    @discardableResult
    func launch(_ shortcut: Shortcut, in sessionID: UUID, from: CGRect) -> Bool {
        guard shortcut.kind == .prompt, !shortcut.text.isBlank else { return false }
        if let pending = flights[sessionID] { land(pending, in: sessionID) }
        flights[sessionID] = PromptFlight(shortcut: shortcut, from: from)
        return true
    }

    func land(_ flight: PromptFlight, in sessionID: UUID) {
        guard flights[sessionID]?.id == flight.id else { return }
        flights[sessionID] = nil
        insert(flight.shortcut, in: sessionID)
    }

    @discardableResult
    func insert(_ shortcut: Shortcut, in sessionID: UUID, washes: Bool = false) -> Bool {
        guard shortcut.kind == .prompt, !shortcut.text.isBlank else { return false }
        let previous = draft(sessionID)
        var next = previous
        let separator = previous.text.isEmpty || previous.text.hasSuffix("\n\n") ? ""
            : previous.text.hasSuffix("\n") ? "\n" : "\n\n"
        next.text += separator + shortcut.text
        drafts[sessionID] = next
        walks[sessionID] = nil
        insertions[sessionID] = PromptInsertion(name: shortcut.name, previous: previous,
                                                washes: washes)
        focusRequests[sessionID] = UUID()
        landings[sessionID, default: 0] += 1
        return true
    }

    func undoInsertion(_ sessionID: UUID) {
        guard let insertion = insertions.removeValue(forKey: sessionID) else { return }
        drafts[sessionID] = insertion.previous
        focusRequests[sessionID] = UUID()
    }

    // An unsent composer: what has been typed, and what has been dropped or pasted onto it.
    struct Draft: Equatable {
        var text: String = ""
        var attachments: [Attachment] = []
        var customInstructions: String?
        // Some of it was spoken rather than typed, which the sent prompt says in the
        // transcript.
        var dictated = false

        var isEmpty: Bool {
            text.isBlank && attachments.isEmpty && customInstructions?.isBlank != false
        }
    }

    func draft(_ sessionID: UUID) -> Draft { drafts[sessionID] ?? Draft() }

    func draftBinding(_ sessionID: UUID) -> Binding<Draft> {
        Binding(get: { self.draft(sessionID) },
                set: { value in self.editDraft(sessionID) { $0 = value } })
    }

    func editDraft(_ sessionID: UUID, _ change: (inout Draft) -> Void) {
        var draft = drafts[sessionID] ?? Draft()
        change(&draft)
        if draft != self.draft(sessionID) { insertions[sessionID] = nil }
        drafts[sessionID] = draft == Draft() ? nil : draft
    }

    func clearDraft(_ sessionID: UUID) {
        drafts[sessionID] = nil
        walks[sessionID] = nil
        insertions[sessionID] = nil
        focusRequests[sessionID] = nil
    }

    // An unsent troubleshoot brief: the problem, the evidence for it, and the two choices
    // the tab makes about how the diagnosis runs.
    struct TroubleshootBrief: Equatable {
        var problem: String = ""
        var incidentTime: String = ""
        var attachments: [Attachment] = []
        var environment: TroubleshootEnvironment?
        var mcpServersEnabled = true
        var dictated = false
    }

    func brief(_ sessionID: UUID) -> TroubleshootBrief {
        briefs[sessionID] ?? TroubleshootBrief()
    }

    func editBrief(_ sessionID: UUID, _ change: (inout TroubleshootBrief) -> Void) {
        var brief = briefs[sessionID] ?? TroubleshootBrief()
        change(&brief)
        briefs[sessionID] = brief
    }

    func clearBrief(_ sessionID: UUID) { briefs[sessionID] = nil }

    func problemBinding(_ sessionID: UUID) -> Binding<Draft> {
        Binding(get: {
            let brief = self.brief(sessionID)
            return Draft(text: brief.problem, dictated: brief.dictated)
        }, set: { value in
            self.editBrief(sessionID) {
                $0.problem = value.text
                $0.dictated = value.dictated
            }
        })
    }

    private struct PromptWalk {
        // The number of steps taken, where one is the most recent prompt.
        var position: Int
        // The text the walk last put in the composer. Once the box holds something else
        // the prompt has been edited, which ends the walk: the arrows belong to the text
        // being written rather than to the history behind it.
        var shown: String
    }

    func isWalking(_ sessionID: UUID) -> Bool {
        walks[sessionID].map { $0.shown == draft(sessionID).text } ?? false
    }

    func restore(_ draft: Draft, in sessionID: UUID) {
        walks[sessionID] = nil
        insertions[sessionID] = nil
        drafts[sessionID] = draft.isEmpty ? nil : draft
    }

    func remove(_ sessionID: UUID) {
        clearDraft(sessionID)
        clearBrief(sessionID)
    }

    @discardableResult
    func recallEarlier(_ sessionID: UUID, history: [String]) -> Bool {
        // A walk already under way carries on from where it reached, whatever is in the
        // box, because the box holds what the last step put there.
        if let walk = walks[sessionID], walk.shown == draft(sessionID).text {
            let next = walk.position + 1
            guard next <= history.count else { return false }
            return show(history[next - 1], at: next, sessionID: sessionID)
        }
        // Starting one is different: with anything written the key keeps moving the
        // cursor, so a prompt part way through being typed is never thrown away.
        guard draft(sessionID).text.isEmpty else { return false }
        // Files waiting to go with the next prompt are the start of one, so they hold the
        // box in the same way written words do.
        guard draft(sessionID).isEmpty, let recent = history.first else { return false }
        return show(recent, at: 1, sessionID: sessionID)
    }

    @discardableResult
    func recallLater(_ sessionID: UUID, history: [String]) -> Bool {
        guard let walk = walks[sessionID], walk.shown == draft(sessionID).text else { return false }
        let previous = walk.position - 1
        guard previous > 0 else {
            clearDraft(sessionID)
            return true
        }
        guard previous <= history.count else { return false }
        return show(history[previous - 1], at: previous, sessionID: sessionID)
    }

    private func show(_ text: String, at position: Int, sessionID: UUID) -> Bool {
        insertions[sessionID] = nil
        walks[sessionID] = PromptWalk(position: position, shown: text)
        drafts[sessionID] = Draft(text: text)
        return true
    }

    // Files joining the unsent prompt. The same file twice in one prompt says nothing
    // new, so one already waiting is skipped.
    func attach(_ found: [Attachment], to sessionID: UUID) {
        editDraft(sessionID) { draft in
            for item in found where !draft.attachments.contains(where: { $0.url == item.url }) {
                draft.attachments.append(item)
            }
        }
    }
}

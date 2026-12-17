import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

struct NewWorkspaceGapTests {
    @Test func aNameIsAllAWorkspaceNeeds() {
        #expect(NewWorkspaceGap(name: "Payments") == nil)
    }

    @Test func aBlankNameAsksForOne() {
        let gap = NewWorkspaceGap(name: "  ")
        #expect(gap == .name)
        #expect(gap?.sentence == "Give the workspace a name to create it.")
    }

    @Test func scratchSaysWhereSessionsWork() {
        #expect(NewWorkspaceKind.note(.scratch, picked: 0, hasLead: false)
            == "Sessions work in a folder of their own.")
    }

    @Test func withProjectsAndNoPickSaysItIsAScratchWorkspace() {
        #expect(NewWorkspaceKind.note(.projects, picked: 0, hasLead: false)
            == "Nothing picked yet. Created like this, it is a scratch workspace.")
    }

    @Test func picksWithNoLeadWorkInTheWorkspaceFolder() {
        #expect(NewWorkspaceKind.note(.projects, picked: 2, hasLead: false)
            == "Sessions work in a folder of their own, with what is picked attached.")
        #expect(NewWorkspaceKind.note(.projects, picked: 2, hasLead: true)
            == "Projects can belong to several workspaces.")
    }

    private let london = TimeZone(identifier: "Europe/London")!
    private let british = Locale(identifier: "en_GB")
    // 3 December 2026, midday in London.
    private let day = Date(timeIntervalSince1970: 1_796_299_200)

    @Test func theSuggestedNameIsScratchAndTheDay() {
        #expect(NewWorkspaceKind.suggestedName(on: day, taken: [], locale: british, timeZone: london)
            == "Scratch 3 Dec")
    }

    @Test func aTakenNameGetsTheNextFreeNumber() {
        #expect(NewWorkspaceKind.suggestedName(on: day, taken: ["scratch 3 dec ", "Scratch 3 Dec 2"],
                                               locale: british, timeZone: london)
            == "Scratch 3 Dec 3")
    }
}

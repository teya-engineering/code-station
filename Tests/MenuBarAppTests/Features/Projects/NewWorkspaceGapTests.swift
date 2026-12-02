import Testing
@testable import MenuBarApp

struct NewWorkspaceGapTests {
    @Test func aNameIsAllAWorkspaceNeeds() {
        #expect(NewWorkspaceGap(name: "Payments") == nil)
    }

    @Test func aBlankNameAsksForOne() {
        let gap = NewWorkspaceGap(name: "  ")
        #expect(gap == .name)
        #expect(gap?.sentence == "Give the workspace a name to create it.")
    }
}

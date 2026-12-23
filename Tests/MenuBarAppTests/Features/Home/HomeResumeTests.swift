import Testing
@testable import MenuBarApp

// The button beside "Still on your mind?" opens the list of every session.
struct HomeResumeTests {
    @Test func theSessionsButtonCountsInPlainWords() {
        #expect(HomeView.allSessionsTitle(1) == "1 session")
        #expect(HomeView.allSessionsTitle(2) == "All 2 sessions")
        #expect(HomeView.allSessionsTitle(12) == "All 12 sessions")
    }
}

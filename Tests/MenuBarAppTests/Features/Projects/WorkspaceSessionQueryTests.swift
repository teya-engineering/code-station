import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

struct WorkspaceSessionQueryTests {
    private func sessions(_ count: Int) -> [ChatSession] {
        let projectID = UUID()
        return (0..<count).map { index in
            var session = ChatSession(projectID: projectID)
            session.title = "Session \(index)"
            session.summary = SessionSummary(lastMessageAt: Date(timeIntervalSince1970: Double(index)),
                                             lastTool: index == 0 ? "Bash · git fetch" : nil,
                                             added: index, removed: index == 1 ? count : 0)
            return session
        }
    }

    @Test func shortLastPageAndDeletion() {
        var query = WorkspaceSessionQuery()
        let six = sessions(6)
        let first = query.results(in: six, unread: { _ in false }, details: { _ in "" })
        #expect(first.window.reading == "1–5 of 6")
        #expect(first.rows.map(\.title) == ["Session 5", "Session 4", "Session 3", "Session 2", "Session 1"])
        query.page = 2
        let last = query.results(in: six, unread: { _ in false }, details: { _ in "" })
        #expect(last.window.reading == "6 of 6")
        #expect(last.rows.map(\.id) == [six[0].id])
        let remaining = query.results(in: Array(six.dropFirst()), unread: { _ in false }, details: { _ in "" })
        #expect(remaining.window.page == 1)
        #expect(remaining.window.last == 1)
        #expect(remaining.rows.count == 5)
    }

    @Test func longListsKeepTheirEndsAndNeighbours() {
        let first = PageWindow(total: 134, page: 1, size: 5)
        #expect(first.numbers == [1, 2, 3, 27])
        #expect(PageWindow(total: 134, page: 15, size: 5).numbers == [1, 14, 15, 16, 27])
        let last = PageWindow(total: 134, page: 27, size: 5)
        #expect(last.numbers == [1, 25, 26, 27])
        #expect(last.reading == "131–134 of 134")
        #expect(PageWindow(total: 25, page: 2, size: 5).numbers == [1, 2, 3, 4, 5])
    }

    @Test func filtersAndSearchReachEveryPageAndResetThePage() {
        var data = sessions(14)
        data[5].isPinned = true
        var query = WorkspaceSessionQuery()
        func matches() -> [String] {
            query.results(in: data, unread: { $0 == data[2].id }) { session in
                session.id == data[2].id ? "checkout-api" : session.summary.lastTool ?? ""
            }.rows.map(\.title)
        }
        query.page = 3
        query.text = "  Git FETCH "
        #expect(query.page == 1)
        #expect(matches() == ["Session 0"])
        query.text = "Checkout"
        #expect(matches() == ["Session 2"])
        query.filter = .unread
        #expect(matches() == ["Session 2"])
        query.filter = .pinned
        #expect(matches().isEmpty)
        query.text = ""
        #expect(matches() == ["Session 5"])
        query.page = 2
        query.filter = .unchanged
        #expect(query.page == 1)
        #expect(matches() == ["Session 0"])
        query.filter = .changed
        query.text = "Session 0"
        #expect(matches().isEmpty)
    }

    @Test func bothSortDirectionsKeepPinsFirstAndUseBothChangeCounts() {
        var data = sessions(12)
        data[4].isPinned = true
        var query = WorkspaceSessionQuery()
        func firstTwo() -> [String] {
            query.results(in: data, unread: { _ in false }, details: { _ in "" }).rows.prefix(2).map(\.title)
        }
        #expect(firstTwo() == ["Session 4", "Session 11"])
        query.page = 3
        query.sort(by: .changes)
        #expect(query.page == 1)
        #expect(firstTwo() == ["Session 4", "Session 1"])
        query.sort(by: .changes)
        #expect(firstTwo() == ["Session 4", "Session 0"])
        query.sort(by: .title)
        #expect(firstTwo() == ["Session 4", "Session 0"])
        query.sort(by: .title)
        #expect(firstTwo() == ["Session 4", "Session 11"])
        query.sort(by: .lastActive)
        query.sort(by: .lastActive)
        #expect(firstTwo() == ["Session 4", "Session 0"])
    }
}

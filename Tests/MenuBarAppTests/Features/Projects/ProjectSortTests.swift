import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// Last-used order is read from the sessions, so an item with none of them and an item
// whose newest session is old have to land somewhere predictable.
struct ProjectSortTests {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(in project: Project, hoursAgo: Double) -> ChatSession {
        var session = ChatSession(projectID: project.id)
        session.createdAt = now.addingTimeInterval(-hoursAgo * 3_600)
        return session
    }

    private func session(in workspace: ProjectWorkspace, lead: Project,
                         hoursAgo: Double) -> ChatSession {
        var session = session(in: lead, hoursAgo: hoursAgo)
        session.workspaceID = workspace.id
        return session
    }

    @Test func ordersByNameIgnoringCase() {
        let projects = [Project(name: "zebra", path: "/z"),
                        Project(name: "Alpha", path: "/a"),
                        Project(name: "beta", path: "/b")]
        let sorted = ProjectSort.name.apply(to: projects.map(SidebarItem.project), sessions: [])
        #expect(sorted.map(\.name) == ["Alpha", "beta", "zebra"])
    }

    @Test func pinnedItemsComeFirstUnderEverySort() {
        let pinned = Project(name: "zebra", path: "/z", isPinned: true)
        let recent = Project(name: "Alpha", path: "/a")
        let sessions = [session(in: pinned, hoursAgo: 100),
                        session(in: recent, hoursAgo: 1)]
        let items = [recent, pinned].map(SidebarItem.project)

        #expect(ProjectSort.name.apply(to: items, sessions: sessions).map(\.name)
                == ["zebra", "Alpha"])
        #expect(ProjectSort.lastUsed.apply(to: items, sessions: sessions).map(\.name)
                == ["zebra", "Alpha"])
    }

    @Test func projectsWithPinnedSessionsComeFirstUnderEverySort() {
        let pinned = Project(name: "zebra", path: "/z")
        let recent = Project(name: "Alpha", path: "/a")
        var pinnedSession = session(in: pinned, hoursAgo: 100)
        pinnedSession.isPinned = true
        let sessions = [pinnedSession, session(in: recent, hoursAgo: 1)]
        let items = [recent, pinned].map(SidebarItem.project)

        #expect(ProjectSort.name.apply(to: items, sessions: sessions).map(\.name)
                == ["zebra", "Alpha"])
        #expect(ProjectSort.lastUsed.apply(to: items, sessions: sessions).map(\.name)
                == ["zebra", "Alpha"])
    }

    @Test func workspacesWithPinnedSessionsComeFirst() {
        let lead = Project(name: "workspace lead", path: "/lead")
        let project = Project(name: "Alpha", path: "/alpha")
        let workspace = ProjectWorkspace(name: "zebra", projectIDs: [lead.id],
                                         leadProjectID: lead.id)
        var pinnedSession = session(in: workspace, lead: lead, hoursAgo: 100)
        pinnedSession.isPinned = true
        let sessions = [pinnedSession, session(in: project, hoursAgo: 1)]
        let items: [SidebarItem] = [.project(project), .workspace(workspace)]

        #expect(ProjectSort.lastUsed.apply(to: items, sessions: sessions).map(\.name)
                == ["zebra", "Alpha"])
    }

    @Test func pinnedSessionsComeBeforeMoreRecentSessions() {
        let project = Project(name: "project", path: "/project")
        var pinned = session(in: project, hoursAgo: 100)
        pinned.isPinned = true
        let recent = session(in: project, hoursAgo: 1)

        let sorted = [recent, pinned].sorted(by: SessionSort.pinnedFirstByLastActivity)

        #expect(sorted.map(\.id) == [pinned.id, recent.id])
    }

    @Test func ordersByTheNewestSessionInEachProject() {
        let old = Project(name: "old", path: "/old")
        let recent = Project(name: "recent", path: "/recent")
        let sessions = [session(in: old, hoursAgo: 40),
                        session(in: recent, hoursAgo: 30),
                        session(in: old, hoursAgo: 2)]

        let sorted = ProjectSort.lastUsed.apply(
            to: [recent, old].map(SidebarItem.project), sessions: sessions)
        // "old" wins on its newest session, not on its oldest or on how many it has.
        #expect(sorted.map(\.name) == ["old", "recent"])
    }

    // The last turn is what counts as use, so a long conversation started days ago is
    // ahead of one opened this morning and left alone.
    @Test func countsTheLastTurnRatherThanWhenTheSessionStarted() {
        let talking = Project(name: "talking", path: "/t")
        let quiet = Project(name: "quiet", path: "/q")
        var going = session(in: talking, hoursAgo: 72)
        going.summary.lastMessageAt = now.addingTimeInterval(-60)

        let sorted = ProjectSort.lastUsed.apply(
            to: [quiet, talking].map(SidebarItem.project),
            sessions: [going, session(in: quiet, hoursAgo: 5)])
        #expect(sorted.map(\.name) == ["talking", "quiet"])
    }

    @Test func projectsWithNoSessionsSitAtTheBottomInNameOrder() {
        let used = Project(name: "used", path: "/u")
        let empty = Project(name: "empty", path: "/e")
        let alsoEmpty = Project(name: "also", path: "/a")

        let sorted = ProjectSort.lastUsed.apply(
            to: [empty, alsoEmpty, used].map(SidebarItem.project),
            sessions: [session(in: used, hoursAgo: 500)])
        #expect(sorted.map(\.name) == ["used", "also", "empty"])
    }

    @Test func interleavesWorkspacesAndProjectsByLastUse() {
        let lead = Project(name: "workspace lead", path: "/lead")
        let recent = Project(name: "recent project", path: "/recent")
        let older = Project(name: "older project", path: "/older")
        let workspace = ProjectWorkspace(name: "Scorecards", projectIDs: [lead.id],
                                         leadProjectID: lead.id)
        let items: [SidebarItem] = [.workspace(workspace), .project(older), .project(recent)]
        let sessions = [session(in: workspace, lead: lead, hoursAgo: 2),
                        session(in: recent, hoursAgo: 1),
                        session(in: older, hoursAgo: 3)]

        let sorted = ProjectSort.lastUsed.apply(to: items, sessions: sessions)

        #expect(sorted.map(\.name) == ["recent project", "Scorecards", "older project"])
    }

    // Grouping only rearranges what the sort has already decided, so the order inside a
    // section has to be the order the items came in.
    @Test func groupingByKindKeepsTheOrderInsideEachSection() {
        let task = Project(name: "task", path: "/task", kind: .adHoc)
        let alpha = Project(name: "alpha", path: "/a")
        let beta = Project(name: "beta", path: "/b")
        let workspace = ProjectWorkspace(name: "workspace", projectIDs: [alpha.id],
                                         leadProjectID: alpha.id)
        let items: [SidebarItem] = [.project(beta), .workspace(workspace), .project(task),
                                    .project(alpha)]

        let sections = ProjectGrouping.kind.sections(of: items)

        #expect(sections.map { $0.group?.title } == ["Tasks", "Workspaces", "Projects"])
        #expect(sections.map { $0.items.map(\.name) }
                == [["task"], ["workspace"], ["beta", "alpha"]])
    }

    @Test func emptyKindsGetNoHeading() {
        let alpha = Project(name: "alpha", path: "/a")

        let sections = ProjectGrouping.kind.sections(of: [.project(alpha)])

        #expect(sections.map { $0.group?.title } == ["Projects"])
    }

    @Test func byProjectGroupingIsOneSectionWithoutAHeading() {
        let alpha = Project(name: "alpha", path: "/a")
        let task = Project(name: "task", path: "/task", kind: .adHoc)

        let sections = ProjectGrouping.byProject.sections(of: [.project(alpha), .project(task)])

        #expect(sections.count == 1)
        #expect(sections[0].group == nil)
        #expect(sections[0].items.map(\.name) == ["alpha", "task"])
        #expect(!ProjectGrouping.byProject.listsSessions)
    }

    @Test func onlyUngroupedListsSessionsOnTheirOwn() {
        #expect(ProjectGrouping.allCases.filter(\.listsSessions) == [.ungrouped])
        #expect(ProjectGrouping.allCases.map(\.label) == ["By project", "By type", "Ungrouped"])
    }

    // The list without headings was saved as "flat" before sessions could stand on their
    // own, and it is still what that saved choice has to bring back.
    @Test func groupingKeepsTheSavedNames() throws {
        let defaults = try #require(UserDefaults(suiteName: "ProjectSortTests.\(UUID())"))
        #expect(Preferences.projectGrouping.read(in: defaults) == .byProject)
        defaults.set("flat", forKey: "projectGrouping")
        #expect(Preferences.projectGrouping.read(in: defaults) == .byProject)
        Preferences.projectGrouping.write(.ungrouped, in: defaults)
        #expect(Preferences.projectGrouping.read(in: defaults) == .ungrouped)
    }

    @Test func ungroupedSessionsMixProjectsInTheRailSort() {
        let alpha = Project(name: "alpha", path: "/a")
        let beta = Project(name: "beta", path: "/b")
        var oldAlpha = session(in: alpha, hoursAgo: 5)
        oldAlpha.title = "apple"
        var newBeta = session(in: beta, hoursAgo: 1)
        newBeta.title = "Zed"
        var midAlpha = session(in: alpha, hoursAgo: 3)
        midAlpha.title = "Mango"
        var pinnedBeta = session(in: beta, hoursAgo: 9)
        pinnedBeta.title = "Yak"
        pinnedBeta.isPinned = true
        let sessions = [oldAlpha, newBeta, midAlpha, pinnedBeta]

        #expect(SessionSort.ordered(sessions, by: .lastUsed).map(\.title)
                == ["Yak", "Zed", "Mango", "apple"])
        #expect(SessionSort.ordered(sessions, by: .name).map(\.title)
                == ["Yak", "apple", "Mango", "Zed"])
    }

    @Test func workspaceSessionsDoNotCountAsStandaloneProjectUse() {
        let lead = Project(name: "lead", path: "/lead")
        let standalone = Project(name: "standalone", path: "/standalone")
        let workspace = ProjectWorkspace(name: "workspace", projectIDs: [lead.id],
                                         leadProjectID: lead.id)
        let items: [SidebarItem] = [.project(lead), .project(standalone), .workspace(workspace)]
        let sessions = [session(in: workspace, lead: lead, hoursAgo: 1),
                        session(in: standalone, hoursAgo: 2)]

        let sorted = ProjectSort.lastUsed.apply(to: items, sessions: sessions)

        #expect(sorted.map(\.name) == ["workspace", "standalone", "lead"])
    }
}

import Foundation
import Testing
@testable import StationCore

struct HomeAbbreviationTests {
    private let home = FileManager.default.homeDirectoryForCurrentUser.path

    @Test func writesTheHomeFolderAsATilde() {
        #expect(home.abbreviatingHome == "~")
        #expect((home + "/code/app").abbreviatingHome == "~/code/app")
    }

    // A sibling whose name starts with the home folder's name is not inside it.
    @Test func leavesOtherPathsAlone() {
        #expect((home + "-other/code").abbreviatingHome == home + "-other/code")
        #expect("/tmp/work".abbreviatingHome == "/tmp/work")
    }
}

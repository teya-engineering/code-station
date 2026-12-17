import Foundation
import Testing
@testable import StationEngine

struct EngineOptionsTests {
    @Test func readsProjectsAndAPort() throws {
        let options = try EngineOptions(
            arguments: ["--project", "/srv/a", "--port", "4100", "--project", "b"],
            currentDirectory: "/home/me")
        #expect(options.projects == ["/srv/a", "/home/me/b"])
        #expect(options.port == 4100)
        #expect(!options.showsHelp)
    }

    @Test func nothingAskedMeansTheDefaults() throws {
        #expect(try EngineOptions(arguments: []) == EngineOptions(arguments: [], currentDirectory: "/"))
        let options = try EngineOptions(arguments: [])
        #expect(options.projects.isEmpty)
        #expect(options.port == nil)
    }

    // A path quoted past the shell still has its ~, and a relative one has its dots.
    @Test func expandsTheHomeFolderAndTidiesAPath() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let options = try EngineOptions(arguments: ["--project", "~/code", "--project", "./x/../y"],
                                        currentDirectory: "/work")
        #expect(options.projects == [home + "/code", "/work/y"])
    }

    @Test(arguments: [["--port"], ["--port", "0"], ["--port", "70000"], ["--port", "http"],
                      ["--project"], ["--verbose"]])
    func turnsAwayABadCommandLine(_ arguments: [String]) {
        #expect(throws: EngineOptions.Failure.self) { try EngineOptions(arguments: arguments) }
    }

    @Test func helpIsAskedForEitherWay() throws {
        #expect(try EngineOptions(arguments: ["--help"]).showsHelp)
        #expect(try EngineOptions(arguments: ["-h"]).showsHelp)
    }
}

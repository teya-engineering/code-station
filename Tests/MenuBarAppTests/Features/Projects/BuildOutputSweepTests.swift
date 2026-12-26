import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

struct BuildOutputTrimTests {
    private let repo: GitRepo
    // Everything written by the test is older than this.
    private let later = Date().addingTimeInterval(60)
    private let swift: Set<BuildOutputKind> = [.swift]

    init() throws {
        repo = try GitRepo()
        try repo.write(".gitignore", ".build/\n")
        try repo.write("Package.swift", "// swift-tools-version:6.0")
        try repo.write("Tools/Lint/Package.swift", "// swift-tools-version:6.0")
        try repo.commit("packages")
    }

    private func build(_ folder: String) throws -> URL {
        try repo.write("\(folder)/arm64-apple-macosx/debug/App.o", "object")
        return repo.url.appendingPathComponent(folder, isDirectory: true)
    }

    private func candidates(untouchedSince cutoff: Date? = nil,
                            owned: Bool = true) -> [String] {
        BuildOutputTrim.candidates(in: repo.path, kinds: swift,
                                   untouchedSince: cutoff ?? later, owns: { _ in owned })
            .map { $0.resolvingSymlinksInPath().path }
            .sorted()
    }

    private func resolved(_ url: URL) -> String { url.resolvingSymlinksInPath().path }

    @Test func findsTheBuildFolderBesideEveryTrackedPackage() throws {
        let root = try build(".build")
        let nested = try build("Tools/Lint/.build")

        #expect(candidates() == [resolved(root), resolved(nested)].sorted())
    }

    @Test func leavesAFolderGitDoesNotIgnore() throws {
        try repo.write(".gitignore", "")
        try repo.commit("track builds")
        _ = try build(".build")

        #expect(candidates().isEmpty)
    }

    @Test func leavesAFolderBesideAnUntrackedPackage() throws {
        try repo.write("Scratch/Package.swift", "// not committed")
        _ = try build("Scratch/.build")

        #expect(candidates().isEmpty)
    }

    // A build run by hand in the terminal leaves no trace in the session, only in the folder.
    @Test func leavesAFolderBuiltSinceTheCutoff() throws {
        _ = try build(".build")

        #expect(candidates(untouchedSince: Date().addingTimeInterval(-3600)).isEmpty)
    }

    @Test func leavesALinkToAFolderElsewhere() throws {
        let elsewhere = ScratchDirectory(prefix: "elsewhere")
        try FileManager.default.createSymbolicLink(
            at: repo.url.appendingPathComponent(".build"), withDestinationURL: elsewhere.url)

        #expect(candidates().isEmpty)
    }

    @Test func leavesACheckoutTheAppDidNotMake() throws {
        _ = try build(".build")

        #expect(candidates(owned: false).isEmpty)
    }

    @Test func trimTakesTheBuildFolderAndNothingElse() throws {
        let folder = try build(".build")
        let trash = ScratchDirectory(prefix: "trash")

        let taken = BuildOutputTrim.trim(
            BuildOutputTrim.candidates(in: repo.path, kinds: swift, untouchedSince: later,
                                       owns: { _ in true }),
            into: trash.url)
        WorktreeTrash.settle()

        #expect(taken.count == 1)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(FileManager.default.fileExists(atPath: repo.url.appendingPathComponent("Package.swift").path))
        #expect(try repo.git("status", "--porcelain").isEmpty)
    }
}

struct BuildOutputKindTrimTests {
    private let repo: GitRepo
    private let later = Date().addingTimeInterval(60)

    init() throws {
        repo = try GitRepo()
        try repo.write(".gitignore", "build/\n.gradle/\ntarget/\nnode_modules/\n")
        try repo.write("settings.gradle.kts", "rootProject.name = \"app\"")
        try repo.write("app/build.gradle.kts", "plugins {}")
        try repo.write("service/pom.xml", "<project/>")
        try repo.write("service/Cargo.toml", "[package]")
        try repo.write("web/package.json", "{}")
        try repo.commit("projects")
    }

    private func build(_ folder: String) throws -> String {
        try repo.write("\(folder)/output", "made by a build")
        return repo.url.appendingPathComponent(folder).resolvingSymlinksInPath().path
    }

    private func candidates(_ kinds: Set<BuildOutputKind>) -> [String] {
        BuildOutputTrim.candidates(in: repo.path, kinds: kinds, untouchedSince: later,
                                   owns: { _ in true })
            .map { $0.resolvingSymlinksInPath().path }
            .sorted()
    }

    @Test func gradleTakesBothItsFoldersBesideAnyOfItsBuildFiles() throws {
        let rootCache = try build(".gradle")
        let moduleBuild = try build("app/build")

        #expect(candidates([.gradle]) == [rootCache, moduleBuild].sorted())
    }

    @Test func aFolderTwoKindsShareIsTakenOnce() throws {
        let target = try build("service/target")

        #expect(candidates([.maven, .rust]) == [target])
    }

    @Test func eachKindTakesOnlyItsOwnFolders() throws {
        let modules = try build("web/node_modules")
        _ = try build("service/target")
        _ = try build("app/build")

        #expect(candidates([.node]) == [modules])
    }

    @Test func leavesAFolderWhoseNameMatchesButHasNoMarker() throws {
        _ = try build("web/build")
        _ = try build("app/node_modules")

        #expect(candidates(Set(BuildOutputKind.allCases)).isEmpty)
    }
}

struct BuildOutputSweepTests {
    private let now = Date()
    private var dayAgo: Date { now.addingTimeInterval(-86_400) }
    private var cutoff: Date { now.addingTimeInterval(-3 * 3600) }

    @Test func aCheckoutIsIdleOnlyWhenEverySessionInItIs() {
        let uses = [
            BuildOutputSweep.Use(checkout: "/quiet", lastActivity: dayAgo, active: false),
            BuildOutputSweep.Use(checkout: "/shared", lastActivity: dayAgo, active: false),
            BuildOutputSweep.Use(checkout: "/shared", lastActivity: now, active: false),
            BuildOutputSweep.Use(checkout: "/open", lastActivity: dayAgo, active: true),
        ]

        #expect(BuildOutputSweep.idleCheckouts(uses, cutoff: cutoff) == ["/quiet"])
    }

    @Test func isOffUntilADelayIsChosen() {
        let defaults = scratchDefaults()

        #expect(Preferences.buildOutputDelay.read(in: defaults) == .never)
        #expect(BuildOutputDelay.never.interval == nil)
        #expect(Preferences.buildOutputKinds(in: defaults) == Set(BuildOutputKind.allCases))
    }

    @Test func keepsTheKindsThePersonTurnedOff() {
        let defaults = scratchDefaults()
        Preferences.setBuildOutputKinds([], in: defaults)

        #expect(Preferences.buildOutputKinds(in: defaults).isEmpty)
    }
}

import Foundation
import Testing
@testable import StationCore

struct ShellEnvironmentTests {
    private let scratch = ScratchDirectory(prefix: "shell-environment")

    // Stands in for the person's shell: it takes the same arguments, runs its "profile"
    // first and then the command it was handed.
    private func shell(profile: String) throws -> String {
        let url = scratch.path("shell-\(UUID().uuidString)")
        try "#!/bin/sh\n\(profile)\nexec /bin/sh -c \"$2\"\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    @Test func readsWhatTheProfileExportsPastItsBanner() async throws {
        let shell = try shell(profile: """
        echo "Welcome back"
        export DOCKER_HOST=unix:///tmp/docker.sock
        export NOTE="two
        lines = fine"
        """)

        let found = try await ShellEnvironment.read(shell: shell, timeout: .seconds(5)).get()

        #expect(found["DOCKER_HOST"] == "unix:///tmp/docker.sock")
        #expect(found["NOTE"] == "two\nlines = fine")
        #expect(found.keys.allSatisfy { !$0.contains("Welcome") })
    }

    @Test func aProfileThatNeverReturnsIsGivenUpOn() async throws {
        let shell = try shell(profile: "sleep 30")

        let outcome = await ShellEnvironment.read(shell: shell, timeout: .seconds(1))

        #expect(outcome == .failure(.init(message: "Your shell took more than 1s to start.")))
    }

    @Test func aShellThatFailsSaysSo() async throws {
        let shell = try shell(profile: "exit 3")

        let outcome = await ShellEnvironment.read(shell: shell, timeout: .seconds(5))

        #expect(outcome == .failure(.init(
            message: "Your shell exited with status 3 before listing its environment.")))
    }

    @Test func outputWithoutBothMarkersIsNotAnEnvironment() {
        #expect(ShellEnvironment.parse("PATH=/bin\0HOME=/Users/me") == nil)
        #expect(ShellEnvironment.parse("\(ShellEnvironment.marker)PATH=/bin\0") == nil)
    }

    @Test func theShellGoesOnTopAndItsFoldersComeFirst() {
        let merged = ShellEnvironment.merge(
            shell: ["JAVA_HOME": "/java/25", "PATH": "/sdk/bin:/usr/bin", "PWD": "/somewhere",
                    "SHLVL": "2", "HOME": "/Users/me"],
            over: ["PATH": "/usr/bin:/opt/homebrew/bin", "HOME": "/Users/me", "PWD": "/app",
                   "APP_ONLY": "kept"])

        #expect(merged == ["JAVA_HOME": "/java/25", "PATH": "/sdk/bin:/usr/bin:/opt/homebrew/bin",
                           "HOME": "/Users/me", "PWD": "/app", "APP_ONLY": "kept"])
    }

    @MainActor @Test func anUnreadOrFailedShellLeavesTheAppsEnvironmentAlone() async throws {
        let environment = ShellEnvironment()
        let base = ["PATH": "/usr/bin", "HOME": "/Users/me"]
        #expect(environment.applied(to: base) == base)

        await environment.load(shell: try shell(profile: "exit 3"), timeout: .seconds(5))

        #expect(environment.state
            == .failed("Your shell exited with status 3 before listing its environment."))
        #expect(environment.applied(to: base) == base)
    }

    @MainActor @Test func aReadShellIsAppliedToWhatAnAgentStartsWith() async throws {
        let environment = ShellEnvironment()

        await environment.load(shell: try shell(profile: "export REGISTRY_TOKEN=abc"),
                               timeout: .seconds(5))

        guard case .read = environment.state else {
            Issue.record("the shell was not read: \(environment.state)")
            return
        }
        #expect(environment.applied(to: ["PATH": "/usr/bin"])["REGISTRY_TOKEN"] == "abc")
    }
}

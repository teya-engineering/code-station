# Contributing to Teya Code Station

This guide covers the development workflow. The design and the decisions behind it live in [`docs/`](docs). For the user-facing overview and normal build instructions, see [README.md](README.md).

## Development setup

You need:

- macOS 15 or later
- The Xcode named in `.xcode-version`
- Git

CI builds, tests and releases with the Xcode named in `.xcode-version`. Use the same one locally (`xcodes install` reads that file). A Swift release can reject or crash on code that another release builds, and the SDK a build links against decides some AppKit behaviour, so a different Xcode can pass locally and fail in CI. To move to a new Xcode, change `.xcode-version`. If no runner image has that version, also change `runs-on` in both workflows.

The app has four Swift package dependencies, which Swift Package Manager resolves automatically: [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm), [SwiftNIO](https://github.com/apple/swift-nio), [Yams](https://github.com/jpsim/Yams) and [swift-markdown](https://github.com/swiftlang/swift-markdown).

Build and run the app:

```bash
./Scripts/swiftpm.sh build --disable-sandbox
./Scripts/swiftpm.sh run --disable-sandbox
```

`Scripts/swiftpm.sh` uses SwiftPM's default build system and records the installed SDK version in the binary, which keeps AppKit's sheet resizing behaviour consistent. It forwards extra options to SwiftPM. `run` starts the app unless you name another product after the options, so `./Scripts/swiftpm.sh run --disable-sandbox station-engine` runs the engine, and anything after the product goes to the program.

Create the app bundle used for normal manual testing:

```bash
./build-app.sh
open "build/Teya Code Station.app"
```

`build-app.sh` builds the `MenuBarApp` executable, copies the SwiftPM resource bundles of the app and of `StationCore` into it, adds the icon and `Info.plist`, and signs it. The result is written to `build/Teya Code Station.app`.

It signs with the first Apple Development certificate in your keychain, or with the one named in `SIGN_IDENTITY`. macOS ties permissions such as Screen Recording and Accessibility to that identity, so they carry over from one build to the next. With no certificate the app is signed ad-hoc, and macOS asks for those permissions again after every build.

Pass `debug` or `release` as its first argument. Any following options go to SwiftPM, such as `./build-app.sh debug --disable-sandbox`.

## Tests

Run the full test suite after changing code:

```bash
./Scripts/swiftpm.sh test --disable-sandbox --no-parallel
```

Run a focused test while iterating:

```bash
./Scripts/swiftpm.sh test --disable-sandbox --no-parallel --filter GitActionsTests
```

Run the suite serially because the AppKit, WebKit, process, and preference fixtures share host resources. SwiftTerm embeds its shader source, so builds do not need the separate Metal shader toolchain.

Pull requests and pushes to `main` run the suite on macOS. Tests live in `Tests/MenuBarAppTests`. They cover session and transcript behavior, CLI stream parsing, Git and worktree operations, terminal and PTY integration, file browsing, Dispatch and OAuth flows, skills, settings, persistence, and UI-facing presentation logic.

CI splits the discovered suites across three separate Mac runners, keeping tests serial on each. Suites are packed by their recorded CI run time in `Scripts/ci-test-timings.json`, so each runner gets about the same amount of work, and a suite with no record yet counts as a typical one. When the runners drift apart, refresh the file from the shard logs of a recent run: save each log with `gh run view --job <id> --log > shard-<n>.log`, then run `python3 Scripts/ci-tests.py timings shard-*.log > Scripts/ci-test-timings.json`. Each batch of at most 25 suites gets a fresh process so UI state does not build up across the whole run. It caches the build and dependencies for the selected toolchain and SDK, and saves the cache before tests run. `Scripts/swiftpm.sh` compares file contents rather than timestamps when it decides what to recompile, so a restored build only recompiles what the commit changed. `Scripts/ci-tests.py` runs the compiled bundle through `Scripts/TestMain.swift`, which keeps the main run loop alive until Swift Testing finishes. AppKit can stop that loop during a test, causing Swift's default async entry point to exit early. The runner checks Swift Testing's event report for every batch so a process that exits early cannot pass. The `test` check passes only when every runner finishes successfully.

Live background-task tests are opt-in because they use the installed agents and their signed-in accounts. They start `sleep 600`, send a follow-up, and cancel the task. Set `CODE_STATION_LIVE_AGENT_TESTS=1` and filter to `AgentSessionLiveTests`; optionally set `CODE_STATION_LIVE_AGENT=codex`, `copilot` or `kiro` to test only one. The Kiro test also hands a session a throwaway MCP server and checks the credits it reports. Codex uses an account-advertised model for this disposable test. Normal test runs use protocol fixtures and make no model calls.

Add tests for behavior and business logic. Trivial view wiring, accessors, and framework behavior do not need dedicated tests.

## Project structure

- `Package.swift` defines three targets and one test target. `StationCore` is a library that holds the session engine and everything it needs: agents, sessions, projects and their store, Git, persistence, processes and the engine server. It has no SwiftUI or AppKit code. `MenuBarApp` is the macOS executable that draws the window on top of it. `StationEngine` builds `station-engine`, which runs the engine with no window, for a Linux machine or a Mac with no screen (see `docs/headless-engine.md`).
- `Sources/StationCore` and `Sources/MenuBarApp` use the same folders (`App`, `Features`, `Infrastructure`), so a feature's model sits under the same path in the core as its views do in the app.
- `Sources/MenuBarApp/App` creates the window, owns shared service lifetimes, and composes the main navigation.
- `Sources/MenuBarApp/Features` groups each feature's views: Projects, Sessions, Changes, PullRequestReviews, Explorer, Design, Tasks, Home, Stats, Notes, Settings, MCP, Skills, Dispatch, Terminal, MobileAccess, Shortcuts, Docker, Trace, Troubleshoot, Sunlight, and CursorEffects.
- `Sources/MenuBarApp/DesignSystem` contains the palette, typography, controls, layout components, and motion.
- `Sources/MenuBarApp/Resources` contains fonts and other app assets. `Sources/StationCore/Resources` contains the mobile page's HTML, CSS, and JavaScript.
- `Tests/MenuBarAppTests` covers both targets and follows the same folders. Shared fixtures live in `Support`.

Put behavior beside the feature that owns it. Code the engine needs goes in `StationCore` and is marked `package`; when it needs something only the app can do, such as a notification or a screenshot, it exposes a hook that the app fills in at launch. `StationCore` must also build on Linux, along with `station-engine` (`Sources/StationEngine`), the small command that runs the engine with no app. The `linux-core` check in the Tests workflow enforces this. Wrap anything that only a Mac has, such as `Darwin`, CryptoKit or `sysctl`, in `#if canImport(...)` or `#if os(Linux)` with a Linux version beside it. To check locally, run `docker run --rm -v "$PWD":/src -w /src swift:6.4-noble swift build --product station-engine --scratch-path /tmp/build`. A view keeps focus, hover, and presentation state; its model owns asynchronous reads and operations.

## Docs and decisions

All docs live in [`docs/`](docs). The decisions behind how the app is built are in [`docs/adrs`](docs/adrs), one short file per topic:

- [Decision records](docs/adrs/0001-decision-records.md) - how ADRs are written and kept current
- [Agent sessions](docs/adrs/0002-agent-sessions.md)
- [Projects, workspaces and worktrees](docs/adrs/0003-projects-workspaces-and-worktrees.md)
- [Local data and processes](docs/adrs/0004-local-data-and-processes.md)
- [Own design system](docs/adrs/0006-own-design-system.md)
- [Dispatch requests](docs/adrs/0007-dispatch-requests.md)
- [Evidence blocks](docs/adrs/0008-evidence-blocks.md)
- [Kiro agent](docs/adrs/0009-kiro-agent.md)
- [OpenCode agent](docs/adrs/0010-opencode-agent.md)
- [Old session cleanup](docs/adrs/0011-old-session-cleanup.md)
- [Swarm](docs/adrs/0012-swarm.md)
- [MCP server names](docs/adrs/0013-mcp-server-names.md)
- [Fixed OAuth clients for MCP servers](docs/adrs/0014-mcp-oauth-clients.md)
- [Find in files](docs/adrs/0015-find-in-files.md)

Guides for working on specific areas:

- [Design system](docs/design-system.md) - tokens, shared parts and motion. Read it before changing anything a person can see.
- [Releases](docs/releases.md) - how to cut a release or hand out a quick build.

Read the ADR for an area before changing an established pattern. When a change alters a decision, update its ADR in the same change so it describes what is true now.

## Before submitting a change

1. Build the package with `./Scripts/swiftpm.sh build --disable-sandbox`.
2. Run `./Scripts/swiftpm.sh test --disable-sandbox --no-parallel`.
3. For UI changes, build the app bundle and check the affected flow in the running app.
4. Review the diff for unrelated generated files or local configuration.
5. Run `./Scripts/check-design-rules.sh`. It fails on the native controls ruled out above, and on `.animation(_:value:)` outside `DesignSystem`. Uses that predate a rule are counted in `Scripts/design-rules-baseline.txt`. A line that really needs an exception carries `// design-rules: allow, <the reason>`.

The `Lint` workflow runs that script and its fixture tests on every pull request, along with `actionlint` and `zizmor` on the workflows and `shellcheck` on the scripts. Run `./Scripts/test-design-rules.sh` when changing the checker. These checks run on Linux and need no build, so they report long before `Tests` does.

Keep commits focused and use a short imperative message such as `Improve session cleanup`.

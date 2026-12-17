# ADR 0018 - Headless engine

## Context

People want their agents to run on a bigger or always-on machine, often a Linux server, and to drive them from the Mac. The engine already serves other clients over a loopback socket (see [ADR 0016](0016-session-engine.md)), but it was built into the Mac app. A Linux machine has no AppKit, no SwiftUI and none of the macOS system calls the app relies on, and a server has no screen to show settings on.

## Decision

**The engine is a library with no UI.** Everything a session needs lives in `StationCore`: agents, sessions, projects and their store, Git, persistence, processes and the engine server. It imports no SwiftUI or AppKit. The Mac app is one program built on top of it, and `station-engine` is another. There is one store, used the same way by both, so a session behaves the same whichever program runs it.

**The core reaches the app only through hooks.** When the engine needs something only the app can do, such as posting a notification or taking a screenshot of a design, it exposes a hook with a quiet default. The app fills it in at launch. A headless engine leaves it empty and loses only that extra.

**The core builds on Linux, and CI keeps it that way.** Anything only a Mac has is wrapped in a platform check with a Linux version beside it: process lookups read `/proc` instead of `sysctl`, the trash follows the freedesktop layout, and hashing uses `swift-crypto` on Linux in place of CryptoKit. The Mac keeps its own code paths unchanged. A required CI job builds `station-engine` on Linux for every pull request. The tests still run on the Mac only, because they need the app, so Linux code is written so its logic also compiles and is tested on the Mac.

**`station-engine` is a small command that runs the engine with no window.** It serves the same socket, on loopback only, with the same token rules as the app's "Let other clients connect" setting. A Mac reaches it through its own SSH tunnel, the same way it reaches Code Station on another Mac. Projects are added with `--project` when it starts, since the protocol has no way to add one, and the store keeps them. The port is kept across starts. On Linux it keeps its files in the XDG folders (see [ADR 0004](0004-local-data-and-processes.md)).

**A headless engine writes its token to a file.** The app shows its token on screen and never writes it down. A server has no screen, so `station-engine` writes the address and token to a file only its account can read, in the per-login runtime folder where there is one, and removes it when it stops. Reading the file needs a login as that account, which is also what the SSH tunnel needs, so the file gives no one access they did not already have.

## Consequences

- One engine and one store serve the Mac app and a server alike. A fix to a session lands in both.
- Code in the core must stay free of UI and build on Linux. The CI job catches a Mac-only call, and fixing it means adding a Linux version, not removing the check.
- The core's types are marked `package` so the app and `station-engine` can use them. A struct the app creates needs a written-out initialiser, since Swift does not share the default one across modules.
- The headless engine has none of the app's extras: no notifications, no design screenshots, no dictation.
- The token and the socket address change on every start, so a client must paste them again after a restart.
- Projects can only be added on the machine itself. Adding one from a client needs a change to the protocol.
- Linux behaviour is checked by building it and by running it in a container, not by the test suite. A bug that only shows on Linux can reach `main`.

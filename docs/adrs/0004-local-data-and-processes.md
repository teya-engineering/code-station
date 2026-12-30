# ADR 0004 - Local data and processes

## Context

Code Station is a local Mac app with no server of its own. The same engine also runs with no app, as `station-engine`, on a Linux machine or a Mac with no screen (see [ADR 0018](0018-headless-engine.md)). Either way it stores conversations and settings, and it starts many child processes: agents, terminals, MCP servers and shortcuts. Data must not be lost or brought back by mistake, and nothing should keep running after the program that started it quits.

## Decision

All data stays on the machine that runs the engine, in plain files it owns. On a Mac:

- Projects, sessions, one transcript file per session, saved requests, shortcuts and review comments live in `~/Library/Application Support/com.teya.code-station/`.
- Managed worktrees live in `~/.code-station/` (see [ADR 0003](0003-projects-workspaces-and-worktrees.md)).
- Small UI preferences use `UserDefaults`. Secrets and tokens use the macOS Keychain.
- Logs live in `~/Library/Logs/com.teya.code-station`.
- MCP servers are defined once in `~/.config/mcp/config.json` and registered from there into each agent's own config.

On Linux, `station-engine` follows the XDG folders, since there are no bundles or Keychain:

- Projects, sessions and transcripts live in `$XDG_DATA_HOME/code-station/` (usually `~/.local/share/code-station/`).
- Logs live in `$XDG_STATE_HOME/code-station/logs/`.
- Preferences, such as the socket's port, use `UserDefaults`, which Linux keeps in `~/.config/station-engine.plist`.
- The socket's token sits in `$XDG_RUNTIME_DIR/code-station/engine.json`, readable only by the account, while the engine runs.

Writes to one transcript happen in order, so a queued write cannot bring back a deleted conversation. Normal edits and streamed replies save in the background. Actions that must not be lost wait for the save. A failed read or write shows a visible warning, and the app keeps the data in memory so the user can retry.

Every process the engine starts is its child and is stopped when the app or `station-engine` quits. A Mac app opened from Finder gets a short `PATH`, so commands are found through `ProcessManager.resolve`, which also checks the usual Homebrew and user tool folders.

An agent is started with the environment the person's own shell exports. A Mac app opened from Finder or the Dock gets almost none of it, so a build an agent runs would miss the Java home, the Docker socket or a registry token that the same build finds in a terminal, and it would hang or fail far from the cause. The app asks the shell once at launch, as a login and interactive shell so every profile file a terminal reads is read, and keeps the answer for every agent it starts. The shell's values go on top of the app's own, its `PATH` folders come first with the app's kept behind them, and what the app sets for one launch still wins. There is no switch and no list of names to copy: a person cannot know which variable a build is missing until it fails, and the terminal drawer and shortcuts already run through the same shell.

The profile is the person's own code, so the read has a time limit and must never hold up the app. If it runs out of time or fails, agents start with the app's own environment, and Settings and the session log say why. Only agents get the shell's environment. Git and the other commands the app runs for itself keep the app's own, so a slow or broken profile cannot touch them. `station-engine` skips the read, since it is started from a shell or a service that already gave it a real environment.

Docker commands support every common engine on a Mac (Docker Desktop, Rancher Desktop, Podman, Colima and OrbStack), and fall back to plainer forms when one engine rejects a command.

## Consequences

- There is no account or sync. A user's data is only on the machine whose engine made it. A Mac using another machine's engine reads it over the socket and keeps no copy.
- Uninstalling the app leaves its data folders behind until the user removes them.
- New command-line integrations must use `ProcessManager.resolve` and run as child processes, or they will miss tools and outlive the app.
- An agent sees what a terminal sees, including any secret the shell profile exports.
- The shell is read at launch, so a change to a profile reaches agents after the app restarts or the person asks Settings to read it again. A turn that is running keeps what it started with.
- An agent started in the first moments after launch, before the read ends, gets the app's own environment. The session log says so.

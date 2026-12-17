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

Docker commands support every common engine on a Mac (Docker Desktop, Rancher Desktop, Podman, Colima and OrbStack), and fall back to plainer forms when one engine rejects a command.

## Consequences

- There is no account or sync. A user's data is only on the machine whose engine made it. A Mac using another machine's engine reads it over the socket and keeps no copy.
- Uninstalling the app leaves its data folders behind until the user removes them.
- New command-line integrations must use `ProcessManager.resolve` and run as child processes, or they will miss tools and outlive the app.

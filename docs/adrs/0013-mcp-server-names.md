# ADR 0013 - MCP server names

## Context

Code Station keeps its MCP servers in one file and registers each of them with Claude Code, Codex and Copilot under the same name. The name is also how the app tells whether an agent already has a server, whether its entry is out of date, and which process, log and session settings belong to it.

The agents do not agree on what a name may hold. Claude Code's `mcp add` refuses anything other than letters, numbers, hyphens and underscores. Codex reads a dot in a config key as a step into a table. Setup guides and other tools hand out names with dots and slashes, and the file can be edited by hand, so names the agents refuse do turn up.

## Decision

A server has one name, and it is the same in Code Station and in every agent. That name may only use ASCII letters, numbers, hyphens and underscores, which every agent accepts. The app never gives a server a different name in one agent to get around that agent's rule: a hidden second name would break the match between the app and the agent, and the agent's tool names would no longer match what the person sees.

- **New names are checked where they come in.** A pasted import that holds a refused name is refused whole, and the message names a version that would work. A site preset with a refused name is shown but cannot be added, since the person adding it may not be able to change the site file.
- **Names already in the file are kept.** The file loads as it is, so nothing is lost or renamed without the person asking. A server with a refused name is left out of bulk sync and cannot be added to an agent, and its page offers a rename with a fixed name filled in.
- **A rename carries its registrations.** When an agent already had the server under the old name, the old entry is removed and the new one added in one run. A server cannot be renamed while it is running, since its process is tracked by name.

## Consequences

- Every server the app registers can be registered with every agent, as far as its name goes.
- A paste from another tool sometimes needs one key edited before it can be added.
- An organisation's site file has to follow the rule for its presets to be usable.
- Session settings that list servers by name are not updated by a rename, so a saved session that limits its servers loses a renamed one from its list.
- Sessions still receive a server with a refused name, which Claude Code accepts in a session's config. Only registering it is held back.

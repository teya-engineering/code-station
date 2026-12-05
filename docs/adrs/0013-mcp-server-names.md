# ADR 0013 - MCP server names

## Context

Code Station keeps its MCP servers in one file and registers each of them with Claude Code, Codex and Copilot under the same name. The name is also how the app tells whether an agent already has a server, whether its entry is out of date, and which process, log and session settings belong to it.

The agents do not agree on what a name may hold. Claude Code's `mcp add` refuses anything other than letters, numbers, hyphens and underscores. Codex reads a dot in a config key as a step into a table. Setup guides and other tools hand out names with dots and slashes, and the file can be edited by hand, so names the agents refuse do turn up.

## Decision

A server has one name, and it is the same in Code Station and in every agent. That name may only use ASCII letters, numbers, hyphens and underscores, which every agent accepts. The app never gives a server a different name in one agent to get around that agent's rule: a hidden second name would break the match between the app and the agent, and the agent's tool names would no longer match what the person sees.

- **New names are checked where they come in.** A pasted import that holds a refused name is refused whole, and the message names a version that would work and is not already taken. A site preset with a refused name is shown but cannot be added, since the person adding it may not be able to change the site file.
- **Names already in the file are kept.** The file loads as it is, so nothing is lost or renamed without the person asking. A server with a refused name is left out of bulk sync and cannot be added to an agent, and its page offers a rename with a fixed name filled in.
- **A rename carries everything kept by name.** When an agent already had the server under the old name, the new entry is added and the old one is removed only once that has worked, so a failed step leaves the agent with the server it had. Sessions that list the server by name, and its log, follow the rename. A server cannot be renamed while it is running or while an agent is still adding or removing it, since both are tracked by name and would be left behind.

## Consequences

- Every server the app registers can be registered with every agent, as far as its name goes.
- A paste from another tool sometimes needs one key edited before it can be added.
- An organisation's site file has to follow the rule for its presets to be usable.
- A server switched off for a session stays off after a rename, and one a session allows stays allowed.
- When a renamed server can no longer be added to an agent, that agent keeps the old entry and the server's page says so.
- Sessions still receive a server with a refused name, which Claude Code accepts in a session's config. Only registering it is held back.

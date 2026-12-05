# ADR 0002 - Agent sessions

## Context

Code Station runs Claude Code, Codex, GitHub Copilot CLI, AWS Kiro CLI and OpenCode. Each agent keeps its own CLI, account and settings, and each speaks a different protocol. The app still has to show one transcript, take follow-up prompts in the same conversation, know when background work ends, and stop that work when the user asks. A person may also want to carry a piece of work from one agent to another without losing the worktree or starting a new session.

## Decision

Each agent runs through its own long-lived protocol, not one process per prompt:

- Claude Code uses its streaming CLI protocol.
- Codex uses its local app server (JSON-RPC).
- Copilot uses its headless server.
- Kiro and OpenCode use their Agent Client Protocol (ACP) servers, through one shared connection (see [the Kiro ADR](0009-kiro-agent.md) and [the OpenCode ADR](0010-opencode-agent.md)).

A session owns one conversation per agent it has used, and only one of them is live at a time. Each conversation is kept under its agent's own resume id. The live agent's process stays open while it has background work, and closes once the conversation is idle with no tasks left. Ending a wait asks the agent to cancel its tasks before the process is stopped and cleaned up.

The agent, model, effort and advisor only change between turns. While a turn runs they are locked, so a turn never runs on mixed settings. There is no queued change: a turn finishes, or is stopped, before anything changes. Access is not part of the lock.

Switching agents never touches the worktree, the branch or uncommitted changes. One agent cannot reuse another's memory, so the next agent is handed a written note by default, and the person can edit it before it goes. The outgoing agent writes the note from the transcript in a throwaway run, since it knows the work best. The person can pick another writer: the agent taking over, which reads the transcript as text and writes its own brief, or the app, which lists the first ask, the edits and the commands without any agent. This keeps a switch possible when the outgoing agent is the one that is down. When the chosen agent does not answer, the app's plain list stands in and the dialog says so. The person can instead hand over the whole transcript as text, or nothing but the worktree. The note goes over as the new agent's first turn, which is sent by the app and stays out of the transcript. A marker in the transcript records every switch and every model or effort change. An advisor change is recorded as a plain note. An agent coming back resumes its own conversation and is only told what happened after it left. A switch that fails before the last step leaves the session as it was. Access never gets looser on a switch unless the person picks it.

Adapters turn each protocol into one shared stream of events, so the transcript, waiting notice and session state work the same for every agent. Unknown events are ignored, and unknown server requests get an explicit error.

`SessionRunner` owns the connection, the prompt queue and cancellation. A prompt sent during a turn joins that turn when the agent supports it (Claude Code and Codex). Otherwise it waits for the turn to end (Copilot, Kiro and OpenCode). Titles and recaps run as normal turns through the same queue, with the session's own advisor setting: a conversation resumed with the advisor in another state misses the prompt cache and is read again at full price. Suggestions an agent cannot predict itself, and handoff notes, are throwaway runs with the advisor off, since they have nowhere to show a consultation.

Settings such as model, access level, workspace roots and MCP servers are resolved before each launch and passed as arguments, server parameters or, for the advisor, the launch environment. A session in a swarm is also handed the swarm's board as one more MCP server for that launch (see [the swarm ADR](0012-swarm.md)). Prompt text is only ever data, so it can never change what the agent is allowed to do. The connection never approves a request outside the session's chosen access level, except a swarm member's calls to its own board, which it cannot work without.

Claude Code's advisor is set per launch and the app never writes Claude's own settings. A session holds its own choice or follows the app default. A named model goes out as `--advisor`, Off sets `CLAUDE_CODE_DISABLE_ADVISOR_TOOL`, and "Claude Code's setting" leaves the launch alone so whatever Claude has saved applies, which is how every session ran before the app knew about advisors. Dropping an advisor the person named always sets the variable, since a missing flag would fall back to Claude's saved one. The app answers `/advisor` itself for the same reason: passed through, it would change the default for every Claude session the person starts, while this session's flag still won. An advisor Claude Code refuses before doing any work is dropped and the turn run once more without it, and the refusal is remembered for that login until the person picks an advisor again, the CLI version changes or the app restarts. The minimum Claude Code version is not raised for the advisor: an older CLI keeps working and offers none. The app reads Claude's settings files to say what "Claude Code's setting" names, but only to label it: what is launched never depends on that reading. Claude Code starts without an advisor that ranks below the session's model, so the app does not offer one: the menu greys it out when the model is known, a pick made before the model changed is kept but shown as unused, and when Claude Code reports the pairing anyway, as it can for a session on Claude's default model, the transcript says so once. The session's model decides whether to consult at all, so a turn may run without a consultation. A consultation shows as an ordinary call in the transcript. Most advisors answer encrypted, readable only by the session's model, so the call opens to a note saying the guidance cannot be shown rather than to nothing. A turn is reported under its main loop's model, never the advisor's.

## Consequences

- The waiting notice, follow-ups and ending a turn behave the same across all five agents.
- A session can list more than one agent, and its transcript holds turns from each, split by markers.
- Winding a conversation back stops at the last agent switch, since the agent before it never saw the turns after it.
- Agents are never run at the same time on one worktree, conversations are never converted from one agent's format to another's, and settings such as MCP servers and skills are not copied between agents.
- The installed Codex, Copilot, Kiro and OpenCode versions must support their server and task APIs. When they do not, the session fails visibly instead of guessing, and a switch to an outdated CLI stops before anything changes.
- Normal tests use recorded protocol messages and make no model calls. Live tests need signed-in accounts and are opt-in.

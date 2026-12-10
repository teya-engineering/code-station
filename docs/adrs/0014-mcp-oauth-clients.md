# ADR 0014 - Fixed OAuth clients for MCP servers

## Context

Most remote MCP servers that sign in with OAuth let the agent register itself as a client. Some providers do not, and hand out a fixed client instead: a client ID, and a local callback port that the provider has allowed as a redirect. Their setup guides give it as an `oauth` object next to the server's URL. A server registered without it adds without complaint and then cannot connect, so losing it is a silent failure.

The agents do not agree on how to hold one. Claude Code keeps the client ID and the callback port with the server, and asks for the secret when it signs in. Codex can be given a client ID but has no lasting setting for the callback port, and its other ways of passing one are on the way out or only last for one run. Copilot has no way to take a fixed client. Kiro and OpenCode are handed servers over ACP, which has no field for one.

The person can also add a client to Claude Code by hand, outside the app, which is how a server registered before the app kept clients gets fixed.

## Decision

A remote server can hold a fixed OAuth client: a client ID, a callback port, or both. It is kept in the app's file, written into every Claude Code session's server list, and given to Claude Code when the server is registered. A local server has no sign-in, so it holds none.

- **Only Claude Code is given the server.** Codex and Copilot refuse a server with a client and say why, and Kiro and OpenCode are not handed it. Registering it with half a client, or with none, would leave a server that looks set up and cannot sign in. An agent that already holds such a server can still remove it.
- **A client secret is never stored.** The app keeps no secrets in its file. Claude Code asks for the secret itself when it signs in.
- **The import keeps what it can and names the rest.** A client with the wrong shape is refused with a message about the client, not a generic one. Any key the app has no place for, inside the client or out, is named under the paste rather than dropped without a word. A hand-edited file with a client that does not read still loads, keeping the parts that do.
- **A client Claude Code holds is not undone by the app.** When the app's server has no client, a client in Claude Code's entry for the same URL is not a difference, and replacing the entry for another reason (a new token, a rename) keeps it. A session's server list keeps it in the same way. A new URL is a new server, and its client is not assumed to carry over.

## Consequences

- A server from a provider without client registration works in Claude Code when added from its setup guide.
- Such a server is Claude Code only from the app. Using it from another agent means setting that agent up by hand.
- Clearing the client in the app does not reach Claude Code, which keeps the one it has. Removing the server from Claude Code and adding it again clears it.
- "Copy command" can include a client the server's page does not show, since it is the one Claude Code already holds.
- A server added to the app before clients were kept needs its client entered and then an update before Claude Code can sign in to it.

# ADR 0014 - Fixed OAuth clients for MCP servers

## Context

Most remote MCP servers that sign in with OAuth let the agent register itself as a client. Some providers do not, and hand out a fixed client instead: a client ID, and a local callback port that the provider has allowed as a redirect. Their setup guides give it as an `oauth` object next to the server's URL. A server registered without it adds without complaint and then cannot connect, so losing it is a silent failure.

The agents do not agree on how to hold one. Claude Code keeps the client ID and the callback port with the server, and asks for the secret when it signs in. Codex can be given a client ID but has no lasting setting for the callback port, and its other ways of passing one are on the way out or only last for one run. Copilot has no way to take a fixed client. Kiro and OpenCode are handed servers over ACP, which has no field for one.

The person can also add a client to Claude Code by hand, outside the app.

## Decision

A remote server can hold a fixed OAuth client: a client ID, a callback port, or both. It is kept in the app's file, written into every Claude Code session's server list, and given to Claude Code when the server is registered. A local server has no sign-in, so it holds none.

- **Only Claude Code is given the server.** Codex and Copilot refuse a server with a client and say why, and Kiro and OpenCode are not handed it. Registering it with half a client, or with none, would leave a server that looks set up and cannot sign in. An agent that already holds such a server can still remove it.
- **A client secret is never stored.** The app keeps no secrets in its file. Claude Code asks for the secret itself when it signs in.
- **The import keeps what it can and names the rest.** A client with the wrong shape is refused with a message about the client, not a generic one. Any key the app has no place for, inside the client or out, is named under the paste rather than dropped without a word. A hand-edited file with a client that does not read still loads, keeping the parts that do.
- **The app's client is the one that counts.** For a server the app manages, what the server's page shows is what Claude Code is given and what a session signs in with. A client in Claude Code's entry that the app does not hold is a difference like any other: the card names it, and an update removes it. Clearing the client in the app reaches Claude Code the same way. One source of truth is easier to reason about than a merge of two, and the page never hides the client a session uses.
- **A preset does not drop a client set by hand.** Presets have no client, so adding a preset again over a server keeps its client while the URL stays the same. A new URL is a new server.

## Consequences

- A server from a provider without client registration works in Claude Code when added from its setup guide.
- Such a server is Claude Code only from the app. Using it from another agent means setting that agent up by hand.
- A client added to Claude Code by hand for a server the app manages is removed by the next update or "Sync all". The card names it first, so the person can enter it in the app to keep it.
- A site preset cannot ship a fixed client. A provider that needs one is added from its setup guide instead.

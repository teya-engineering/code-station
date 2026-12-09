# ADR 0010 - OpenCode agent

## Context

People who use OpenCode want to run it in Code Station the way they run the other agents: with their own providers, inside the app's transcript, permissions and changes view. OpenCode is not tied to one account. It reaches models through whatever providers are connected to it, and with none it still runs a few free models of its own.

OpenCode version 2 speaks the Agent Client Protocol (ACP) over standard input and output, as Kiro does. Version 1 is a different program with a different protocol and is not supported. Some of OpenCode's defaults do not suit a desktop app: out of the box it runs every tool without asking, and several of its commands start a shared background service that keeps running after they finish.

## Decision

Code Station runs OpenCode version 2 only through its official CLI, as a session server: `opencode acp`. It shares the app's ACP connection, stream reader, history importer and skill copying with Kiro (see [the Kiro ADR](0009-kiro-agent.md)). Only the places where the two differ are told apart.

OpenCode ships as a **beta**, marked BETA wherever it can be picked, like Kiro. Leaving beta is one flag.

- **Permissions.** The app hands OpenCode its settings in `OPENCODE_CONFIG_CONTENT`, which OpenCode reads last. Its permissions are one ordered list, and the last rule that matches wins. The app's rules make every step ask, except looking around the project, so the session's access mode and the question card decide. Those rules would hide the person's own, so the app reads the person's OpenCode files and puts their rules back after its own. What they allow or deny in OpenCode still holds, and only OpenCode's built-in "allow everything" is replaced. Edits inside the session's folders are answered by the access mode, the same way as for Kiro. "Risky only" and effort are not offered, for the same reasons as Kiro.
- **Resuming.** A live session resumes its conversation without replaying it, since the app already holds it. Importing loads a copy and reads the replay, as for Kiro.
- **Cost.** OpenCode reports what a conversation has cost in dollars, as a running total from its first turn, and does not report it on resume. The app keeps the last total for each OpenCode conversation and counts only what grows past it.
- **Models and providers.** The model list comes from OpenCode. The account row lists the connected providers. A working answer with none connected still counts as ready, since the free models need no sign-in.
- **No lingering service.** Every command the app runs on its own passes `--standalone`, so nothing stays running after it. The session server leaves nothing behind either.
- **One-shot runs.** Prompt suggestions and second opinions run as `opencode run` with settings that deny every tool. A second opinion may also read. These rules come last and nothing follows them, so no saved allowance can loosen them.
- **Skills.** OpenCode has no command for marketplace packages. Installing one copies the package's skills into OpenCode's config folder, as for Kiro.

## Consequences

- OpenCode sessions get the same transcript, permission card, queue, changes view and follow-ups as the other agents, on the person's own providers.
- A rule the person set in an OpenCode file the app does not read is hidden by the app's rules while a session runs. That makes the session ask more, never less.
- Servers in OpenCode's own configuration always load, even in a session with MCP switched off. OpenCode does not take SSE servers, so those are not handed to it. Nor is a remote server that signs in with a fixed OAuth client, since ACP has no field for the client.
- An imported session's first new turn also counts the cost of the conversation before it, since there is no earlier total to start from.
- The app depends on details OpenCode may change, such as how it merges settings and the shape of its ACP messages. A changed protocol fails sessions visibly.
- Protocol behaviour is covered by tests built from recorded ACP messages and a fake ACP server.

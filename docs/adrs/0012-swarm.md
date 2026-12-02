# ADR 0012 - Swarm

## Context

Some tasks split cleanly: one change per file, package or repository, or several questions that can be looked into side by side. One session works through them one after another and fills a single context with all of them. People also want a second agent to check the work with a fresh context before they see it. Running several sessions by hand works, but the person then carries every message between them.

## Decision

**`/swarm <task>` turns a session into a team's coordinator.** The coordinator splits the task, adds named workers and verifiers, judges what comes back, and reports to the person. It is told not to do the technical work itself, so it stays free to answer while the others work.

**Every member is an ordinary session.** It runs, shows, stops and is deleted like any other, on any of the five agents, in any mix. A member keeps its own conversation, model and access, so a verifier can run on a different agent from the workers it checks.

**Members talk only on one shared board.** Every assignment, question and report is a numbered post on the board, addressed with `@name`, a numbered group such as `@fix` (for `fix-1`, `fix-2`), or `@all`. Nobody messages another member privately, so the board is the whole record. A post addressed to a name nobody answers to is refused rather than lost. An `@word` in the text that matches no member is left as text, so a brief can say "report to @verifier" before the verifier is added, and quoted code can say `@MainActor`. Names are never reused, so an old post always points at the member it meant.

**The board reaches the agents as an MCP server the app runs.** It listens on the loopback interface, and each member is given an address of its own, which is how the board knows who is calling. Each agent is handed the server for that launch alone, through its own way of taking an extra server, so nothing is written to the agent's configuration and a session outside a swarm launches as before. The board's tools run without asking, since a member cannot do its job without them. Only the coordinator can add, remove and merge members.

**A waiting member costs nothing.** A member with no turn running has no process. A post that names it starts its next turn with the posts it has not seen, at once if it is free, or as soon as its current turn ends. Its state is read from that: working while a turn runs, waiting between turns, and removed once it has been taken off the board.

**Each worker gets its own worktree of every repository in the coordinator's session.** Each worktree forks from the coordinator's branch, on a branch named after the swarm and the member. Agents still never run at the same time on one checkout (see [ADR 0002](0002-agent-sessions.md)), and a task that spans several repositories splits the same way as one that spans several files. Work reaches the coordinator only when it merges a worker's committed branch into its own checkout. A merge that conflicts is undone and the conflicting files are named. A member that still has work the coordinator does not have is not removed unless the coordinator says to throw that work away.

**The board is kept with the app's other data.** A swarm outlives a relaunch, and its posts stay after their members are removed.

## Consequences

- A swarm costs as much as its members' turns together, which is several times what one session would spend. It suits broad work, not small or tightly coupled changes.
- A swarm needs every project in the session to be a Git repository, since every worker needs a worktree.
- The app has to keep one more server running while any swarm exists, and each agent's way of taking an extra MCP server is part of what the app depends on.
- The coordinator is an agent, so how well it splits the task and briefs its members depends on the agent and the prompt. The app enforces names, addressing and who may change the team, not the quality of the plan.
- Workers can still edit the same file in their own worktrees. That shows up as a conflict when the coordinator merges, not while they work.

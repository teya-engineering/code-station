# ADR 0012 - Swarm

## Context

Some tasks split cleanly: one change per file, package or repository, or several questions that can be looked into side by side. One session works through them one after another and fills a single context with all of them. People also want a second agent to check the work with a fresh context before they see it. Running several sessions by hand works, but the person then carries every message between them.

## Decision

**A swarm is started from a seat on the session's header dock, not from a command.** The Swarm seat is always on the Chat tab, so the feature can be found without knowing its name. With no swarm it opens a panel that asks for the task. In a swarm it shows and hides the board, says how many members are working, and marks when one of them waits on the person.

**Starting a swarm turns the session into the team's coordinator.** The coordinator splits the task, adds named workers and verifiers, judges what comes back, and reports to the person. It is told not to do the technical work itself, so it stays free to answer while the others work. The person still talks only to the coordinator, in the chat. The board has no composer.

**The team the person asks for is a wish, not a limit.** The panel offers how many workers, which agent they run on, and whether another agent verifies their work. These go into the coordinator's first prompt. The app does not hold the coordinator to them, since only the coordinator has read the code and knows how the task divides. The board keeps only how many members were asked for, so the pane can hold a place for each before it joins.

**Every member is an ordinary session.** It runs, shows, stops and is deleted like any other, on any of the five agents, in any mix. A member keeps its own conversation and model, so a verifier can run on a different agent from the workers it checks.

**A member does not stop to ask about every command.** Nobody watches a member's session, and a worker cannot finish without running commands, if only to commit. A member starts with the coordinator's access, but where that access would ask about every command, an agent that can judge risk itself does so instead: Claude Code asks only about risky steps, and Codex has its reviewer approve inside the sandbox. A stricter choice, such as asking about every step, is kept. Plan mode is never handed on, since a member that cannot change anything can never finish. Kiro and OpenCode have no judge of their own, so a member on either still asks.

**Members talk only on one shared board.** Every assignment, question and report is a numbered post on the board, addressed with `@name`, a numbered group such as `@fix` (for `fix-1`, `fix-2`), or `@all`. Nobody messages another member privately, so the board is the whole record. A post addressed to a name nobody answers to is refused rather than lost. An `@word` in the text that matches no member is left as text, so a brief can say "report to @verifier" before the verifier is added, and quoted code can say `@MainActor`. Names are never reused, so an old post always points at the member it meant.

**The board reaches the agents as an MCP server the app runs.** It listens on the loopback interface, and each member is given an address of its own, which is how the board knows who is calling. Each agent is handed the server for that launch alone, through its own way of taking an extra server, so nothing is written to the agent's configuration and a session outside a swarm launches as before. The board's tools run without asking, since a member cannot do its job without them. Only a call that names one of those tools exactly counts, because the agent writes a call's title and a shell command could borrow the server's name. Only the coordinator can add, remove and merge members.

**A waiting member costs nothing.** A member with no turn running has no process. A post that names it starts its next turn with the posts it has not seen, at once if it is free, or as soon as its current turn ends. Its state is read from that: working while a turn runs, waiting between turns, and removed once it has been taken off the board or its session deleted. Posts count as read only once they are on their way, so a session that cannot take them leaves them for its next wake.

**Each worker gets its own worktree of every repository in the coordinator's session.** Each worktree forks from the coordinator's branch, on a branch named after the swarm and the member. Agents still never run at the same time on one checkout (see [ADR 0002](0002-agent-sessions.md)), and a task that spans several repositories splits the same way as one that spans several files. Work reaches the coordinator only when it merges a worker's committed branch into its own checkout. A merge is refused while the coordinator's checkout has uncommitted changes, because undoing a merge that conflicts cannot always bring them back. A merge that conflicts is undone and the conflicting files are named. A member that still has work the coordinator does not have, or whose work cannot be checked, is not removed unless the coordinator says to throw that work away.

**The board says what happened as well as what was said.** A post can say what it is for: a brief, a problem, or a sign-off. A brief is the post that adds a member. A problem and a sign-off are what the sender says they are. When a member joins, is merged or is removed, the board keeps the time, and for a merge its size, so the pane can show these between the posts.

**The pane is one view of the board, drawn as a branch graph.** Each member is a lane and each post is a thread from its author's lane to every lane it reached, with time running down the page. A worker's lane forks from the coordinator's where it joined and bends back into it where it was merged. This answers who needs the person, what was said and how far the work is from merged without a click. A member's details open from its head above its lane. Picking a member dims the rest instead of hiding it, so the graph keeps its shape.

**A verifier guards the merge, not polish, and gets a fixed number of rounds.** Every round of problems costs a worker turn and often a full build, and a verifier left alone keeps finding one more thing. So a verifier blocks only on a broken build or test, work that misses its brief, or a broken repository rule. Everything else goes into its sign-off as notes. A failure that also happens without the diff is not the worker's to fix. The board refuses a verifier's third problem post to the same worker. Past that point the verifier signs off with notes or raises the problem with the coordinator, who decides. Checks are asked for once: workers run the ones nearest their change, the verifier the wider ones, and the coordinator builds again only after merging more than one branch.

**Each member has a scratch folder the app owns.** A member that checks work outside its own worktree, such as a verifier building a worker's change, needs somewhere to put copies, logs and caches. Left to choose, an agent picks a temporary folder the app never hears of, and a copied build cache there can run to many gigabytes that outlive the swarm. So each member is told the folder, it is the member's temporary folder for its whole launch, and an agent with a sandbox may write there. It sits in the system's temporary folder and goes when the member does. Any folder no live member owns is cleared, including on the next launch.

**A member's question can be answered from the board.** A member's risky step still waits for the person. The seat, the sidebar and the pane all show which member is waiting, and the pane takes the answer, so the person does not have to open the member's session.

**The swarm tells the person it is done through its coordinator, and only once the whole team has stopped.** The coordinator's turn often ends while it waits for reports, but the swarm is still at work, so the coordinator reads as running while any member has a turn running. A member's turn ending, or the coordinator's while its team still works, plays no sound and leaves nothing to come back to. A member whose turn fails still says so, since nobody else will. The finish is told once: when the coordinator's last turn ends, or when the last member stops without waking it.

**The board is kept with the app's other data.** A swarm outlives a relaunch, and its posts stay after their members are removed.

**Ending a swarm removes it whole.** The person ends a swarm from its pane. The members' sessions, their worktrees, their scratch folders and the board all go, and the coordinator goes back to being an ordinary session with its conversation. The app warns first about any member whose work was never merged, since that work cannot be had back. A swarm that has only finished is not ended: its board stays to be read until the person ends it.

## Consequences

- A swarm costs as much as its members' turns together, which is several times what one session would spend. It suits broad work, not small or tightly coupled changes.
- A swarm needs every project in the session to be a Git repository, since every worker needs a worktree.
- The app has to keep one more server running while any swarm exists, and each agent's way of taking an extra MCP server is part of what the app depends on.
- The coordinator is an agent, so how well it splits the task and briefs its members depends on the agent and the prompt. The app enforces names, addressing and who may change the team, not the quality of the plan.
- A member's risky steps still wait for the person. They are asked in the member's session and in the swarm pane, never in the coordinator's chat.
- A session leads one swarm at a time. To start another, the person ends the first or uses a new session.
- A member is a tile in a strip on its coordinator's card in the sidebar, not a session of its own beside it. The strip keeps one height whatever the size of the team.
- Workers can still edit the same file in their own worktrees. That shows up as a conflict when the coordinator merges, not while they work.

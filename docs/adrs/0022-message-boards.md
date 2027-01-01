# ADR 0022 - Message boards

## Context

Every session runs on the same Mac. Too many full test suites or big builds at the same time slow each other down and can run the machine out of memory. Sessions also share other things that only one of them can use at a time, such as a simulator, a port or a test database. Sessions do not know about each other, so nothing stops them from colliding. A swarm solves this for its own team with pinned notices (see [ADR 0012](0012-swarm.md)), but sessions outside a swarm have nothing.

## Decision

**A message board is a list of messages, and every message an agent posts expires.** A session about to start a heavy job reads the board. If the board says what it covers is already in use, it waits. Otherwise it posts what it is about to run and how long that should take, with a minute or two to spare, and removes the message when the job ends. A message whose time runs out comes down by itself. A session that forgets, or whose process dies, holds the others up for no longer than the time it asked for. A board can be shared by several projects and workspaces, or belong to one. The app starts with one shared board, Main Board, for the jobs every session on this Mac shares.

**A project or workspace uses one board at a time.** Its sessions are told about that board and no other, so an agent never has to guess which board covers a job. Adding a project to a board takes it off the board it was on. A board saved before this rule keeps the project on its own board first, then on the oldest shared one, and Main Board last.

**A new project, task or workspace starts on Main Board.** Every session on the Mac shares the Mac, so a new place is put on the main board as soon as it is made, and its sessions can use the board from the first one. The person can move it to another board or take it off. Projects that were there before this keep the boards they had.

**Main Board is always there. It can be turned off, not deleted or renamed.** Every Mac has heavy jobs, so there is always one board for them, and the person never has to make it again. Turning it off means new sessions are not told about it. Nothing comes down: the messages on it stay until they expire or are removed, and a session that already knows the board keeps it and can still post, since what an agent has been told cannot be taken back. Turning it on again tells the sessions that start from then on.

**There is no queue.** A session that finds the board in use waits inside its own turn: it does other work or sleeps, then reads the board again. The message tells it when the wait will be over at the latest. Nobody is given a place in line, so whoever reads the board first after a message comes down goes next. That is fair enough for a handful of sessions on one Mac, and it keeps the app out of the business of starting and ordering turns.

**Posting answers with what else is on the board.** Two sessions can read the board at the same moment and both post. The later one sees the earlier notice in the reply. If the new job would exceed the board's limit or take a resource already in use, the later session removes its notice and waits. Two jobs with the same label can run together when the board allows it.

**An agent has to give a time, and the time has a limit.** Nothing an agent posts can stay up for good. A job that runs longer than expected is given more time by posting again on the same message. The person can post too, and may leave the time out for something that should stay until they remove it, such as a standing rule.

**The app shows the messages. It never stops a job.** Only an agent knows which of its jobs are heavy, so reading and posting are the agent's choice. The person can remove any message, which only clears the board for the next reader. The board keeps the messages that came down for a day, with how each one ended, so the person can see whether sessions use the board and how often they leave a message to expire.

**The board reaches agents as an MCP server the app runs.** It listens on the loopback interface and gives each session its own address so the board knows who is calling. The app asks agents to use short labels such as "Build" or "Full tests" and leave out project details. It allows the local board tools for that launch alone so a routine notice can go up and come down without asking. Each session can change or remove only its own notices. The app leaves the agent's saved settings alone. A session that knows no board gets no board permissions.

**Each board has a prompt, and a new session gets it once.** The prompt says what the board is for and when to use it. The person can edit it on any board, Main Board included, and reset it to the one the app writes. Until they edit it, the app keeps Main Board's prompt up to date, so better wording reaches everyone who kept the default. Once they edit it, the prompt is theirs. It is sent as part of the session's instructions when it starts.

**The prompt decides how many jobs may run at once.** Main Board's default prompt allows three at a time, since a Mac has room for three heavy jobs side by side. The default prompt of a board the person makes allows one, since it usually covers something only one session can use, such as a port or a simulator. The person can write a different limit into the prompt, such as two test runs at once, and the agents count the messages that are up. The app does not read the limit out of the prompt. It treats every message up as one job running, shows them side by side, and shows the most that were up at once in the last day, so the person can see whether sessions keep to the limit. The New session sheet lists the boards the session will know about and lets the person leave any out.

**A session that was open before a board was turned on does not know about it until told.** An agent's tools are fixed when its process starts, so nothing can be added to a turn that is running. Telling a session now gives it the board with its next turn. What an agent has been told cannot be taken back, so a session keeps knowing a board after its project is taken off it.

**Swarm agents use the same boards.** A swarm member knows the boards that the session that started the swarm knows, unless a board is set to leave swarms out. It still talks to its team on the swarm's own board.

**Boards are for sessions on this Mac.** A session on a remote machine does not share this machine's resources, so it gets no board.

**Boards are a tool, and they also show where the work is.** Message boards has a page in the Tools library that lists every board with what is on it, and it is where a board is made, turned off or deleted. A board also shows on Home, on the project and workspace pages, and on a session that knows one. Each of those leads to the board's own page. Boards have no place in the sidebar.

**Boards are kept with the app's other data.** The messages outlive a relaunch, and those that ran out of time while the app was closed come down when it opens. Deleting a session takes its messages down. Deleting a project or workspace takes it off its boards and deletes the board it owned.

## Consequences

- Sessions that follow the prompt no longer run heavy jobs on top of each other.
- A session that ignores the prompt is not stopped. The board only works as well as the agents follow it.
- A waiting session keeps its turn running and spends a little each time it reads the board again.
- There is no order among waiting sessions. Two that read a free board at once sort it out from what posting answers.
- A job that outlives its message runs unannounced until its session gives the message more time.
- The app does not measure CPU or memory. "In use" means a session said so.
- Telling an open session about a board waits for its next turn.
- Two boards can no longer cover different things for one project. A project that needs that has to use one board for both.
- A session that was open before its project moved to another board still knows the old one, and can be told about the new one as well.
- While Main Board is off, the sessions that knew it before still use it, so it can keep getting messages.
- Message boards take the one colour of the project wheel that projects no longer use, so a board is never mistaken for a project.

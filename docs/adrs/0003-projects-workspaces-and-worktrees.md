# ADR 0003 - Projects, workspaces and worktrees

## Context

People run several agents at once, often on the same repository, and sometimes on a change that spans more than one repository. Two agents editing the same checkout would trip over each other. Other work needs less than a project: a question answered from logs or documents through MCP servers and skills needs no code at all, and a folder of notes is not worth a place in the project list.

## Decision

A project is a reference to a folder on disk. A workspace is a reusable group of members, and it can hold any number of them, none included. A member is a project, or a plain folder that the workspace holds without it being a project: it has no row in the sidebar and is forgotten once nothing uses it. The lead member's folder is the agent's working directory. The others are attached to the same conversation.

A workspace with no member is still a place to work. Its sessions run in an empty folder the app makes for that workspace, so a person can use their MCP servers and skills without picking any code. The folder is a fresh Git repository with no commits, so scratch work can be committed, diffed and branched like any project. The folder belongs to the workspace and is deleted with it.

A workspace with members can be set to work in that same folder of its own. Then no member leads: every one is attached to the session for context, and the agent is told to change one only when asked. This suits work that reads across several repositories without belonging to any of them. Naming a lead ends it.

A session can work in a member's folder directly, or in a Git worktree with its own branch. In a workspace, each Git member can get its own worktree. The app manages these worktrees under `~/.code-station/`, which keeps paths short and free of spaces.

New work starts from a project's base branch. That is origin's default branch unless the person picks another remote branch for the project, as a fork does with `upstream/main`. The checks before a session starts fetch the base's remote and measure the folder against it, a new worktree starts from it, and the Changes view compares with it unless the person picks another branch or a pull request names its own. Pushing still goes to origin: a worktree's branch does not track the branch it started from, so its first push publishes it to origin under its own name rather than to the remote it was cut from. Commits made on the default branch itself can be pushed as they are, or moved to a new branch for a pull request: the new branch is pushed to origin first, then the default branch goes back to what its remote has. The folder stays on the default branch unless its uncommitted work depends on those commits, in which case it follows them to the new branch. The app opens the host's page for a new pull request and leaves the writing of it to the person. The choice is kept with the project in the app's own data, not in the repository's git config, so the app never writes settings into a person's repository.

When a session starts, it records its own folders and worktree choices. Editing a workspace later does not change a conversation that already exists. This also holds for a session that started with no member: it keeps working in the workspace's own folder after a project is added, since moving it would lose the agent's conversation. Only sessions started afterwards work in the new lead.

A workspace made for a short job can remove itself once it has sat with no session for a set number of days. The rule is off unless the person turns it on, when they make the workspace or later from its page, where they can also change the days or turn it off again. The wait counts from when the last session went, or from when the rule was turned on if that came later, so time spent empty before the rule existed is never held against the workspace. Removal follows a one hour warning, and takes only the grouping and the workspace's own folder: its projects and their files stay.

Attaching a project to a session adds it to both the session and its workspace. A single-project session moves into a new workspace containing both projects. That workspace is a by-product rather than something the person set out to make, so it removes itself once it has sat empty for a week by default, unless they turn that off before attaching. A workspace the session is already in keeps its own rule.

A project that outgrows itself can be converted to a workspace. Converting makes a new workspace that the project leads, with whatever other projects the person picks attached. The project itself does not change: it stays in the project list with its sessions, which keep working where they started. A conversion only adds, so it never moves a conversation or takes away a place the person already works in, and they can delete the new workspace without losing anything.

A swarm's coordinator can create sessions too. Each worker or verifier it adds gets a new worktree of every Git project in the coordinator's session, forked from the coordinator's branch, and its work reaches the coordinator only through a merge (see [the swarm ADR](0012-swarm.md)). Creating one does not move the person away from the session they are looking at.

Each attached project can use its folder, a new worktree, or a worktree already on disk. The session's linked Design conversation gets the same checkout. A note in each conversation's draft names the new folder and asks the agent to read its local instructions on the next turn. A failed save restores the session and workspace and removes any worktree created for the attachment.

Work often grows past the session it started in: a bug found in one service turns up in another, and the agent goes and fixes it there too. The app reads each session's transcript, as a turn ends and as the session opens, for work in a known project the session does not hold, and suggests attaching it. It never attaches on its own, since that changes the session and its workspace. A change, a commit or a pull request there is enough to suggest it. Reading is how an agent looks around, so reads count only once enough separate calls add up across several files and more than one turn. A worktree of a known project counts as that project, wherever it lives, and the suggestion attaches the checkout the work is in, since any other would leave the work out. A project the person turns down is not suggested again for that session. A folder that is not a project yet is not suggested, since an agent often edits scratch copies it throws away. The exception is a pull request opened on a repository no project holds: that is work worth keeping, so the app offers to clone the repository as a project, on the pull request's branch, and attach it. It clones rather than adopts the agent's own checkout, which often sits in a temporary folder the system clears. A run of a task, which cannot take in another project, gets no suggestions.

A session owns the worktrees it made, including one its agent made while working in it, and removes them when it goes. A worktree that was already there when it was attached is borrowed: it belongs to the person or the session that made it, so it stays. A worktree is never removed while another session still works in it. When its owner goes first, a session that borrowed it takes it over, so it goes with the last session that uses it.

Removing a project from the app takes it out of every workspace that held it and removes the sessions that worked in it. The workspaces stay, with whatever members are left.

## Consequences

- Sessions can run side by side on the same repository without sharing a checkout.
- A fork needs no rebase onto upstream before a pull request, since its sessions start from upstream already. A base whose remote or branch is later removed falls back to origin's default.
- The app can move a fork's local default branch up to upstream, but never rebases it onto upstream. That branch's own commits usually live on origin too, and a rebase would force the next push.
- Worktrees take disk space, so the app removes a session's own worktrees with the session and cleans up any it finds left behind. A borrowed worktree is left for whoever made it.
- The history the agents kept for a worktree goes with the worktree, since no one can resume a conversation once its folder is gone. Claude Code files history by folder and keeps it for a month, so its folder is removed. Codex never deletes a thread on its own and keeps its history in databases of its own, so Codex is asked through its app server to delete every thread filed under the worktree, including helper runs and review subagents. History for any other folder, such as a project's own, is never touched.
- A conversation can grow to cover another project without losing its history or changing other sessions in the workspace.
- A workspace needs only a name, so the same screens serve a question with no code behind it, one project, or a change across several.
- A folder can be a plain folder in a workspace and later become a project. It keeps its identity, so the workspaces and sessions that use it carry on.
- A workspace with no lead gives up what a lead brings: its terminal has no project to open in, and no project's local instructions load on their own.
- A session that started with no member reads a project added later as an attached folder. Settings an agent loads only from its working directory apply to sessions started after the add.

# ADR 0003 - Projects, workspaces and worktrees

## Context

People run several agents at once, often on the same repository, and sometimes on a change that spans more than one repository. Two agents editing the same checkout would trip over each other.

## Decision

A project is a reference to a folder on disk. A workspace is a reusable group of projects with one lead project, whose folder is the agent's working directory. The other projects are attached to the same conversation.

A session can work in the project folder directly, or in a Git worktree with its own branch. In a workspace, each Git project can get its own worktree. The app manages these worktrees under `~/.code-station/`, which keeps paths short and free of spaces.

When a session starts, it records its own project paths and worktree choices. Editing a workspace later does not change a conversation that already exists. Attaching a project to a session adds it to both the session and its workspace. A single-project session moves into a new workspace containing both projects. That workspace is a by-product rather than something the person set out to make, so it removes itself once it has sat empty as long as an old session may, unless they turn that off before attaching. A workspace the session is already in keeps its own rule.

A swarm's coordinator can create sessions too. Each worker or verifier it adds gets a new worktree of every Git project in the coordinator's session, forked from the coordinator's branch, and its work reaches the coordinator only through a merge (see [the swarm ADR](0012-swarm.md)). Creating one does not move the person away from the session they are looking at.

Each attached project can use its folder or a new worktree. The session's linked Design conversation gets the same checkout. A note in each conversation's draft names the new folder and asks the agent to read its local instructions on the next turn. A failed save restores the session and workspace and removes any worktree created for the attachment.

## Consequences

- Sessions can run side by side on the same repository without sharing a checkout.
- Worktrees take disk space, so the app removes a session's worktree with the session and cleans up any it finds left behind.
- A conversation can grow to cover another project without losing its history or changing other sessions in the workspace.

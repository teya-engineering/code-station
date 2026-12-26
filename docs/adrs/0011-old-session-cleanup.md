# ADR 0011 - Old session cleanup

## Context

Sessions pile up. Every question asked in passing leaves one behind, and a session that ran in a worktree leaves a whole checkout on disk as well. Nobody clears them by hand, so the app has to.

Deleting a session can destroy work that exists nowhere else: uncommitted changes, commits that were never pushed, or a design that was never built. It can also remove something the person has not looked at yet. A cleanup that is safe enough to leave on must never surprise anyone, and one that always asks first never finishes, because the list it asks about only grows.

## Decision

Cleanup is driven by rules the person sets, and by nothing else. There is one rule for each condition a session can be in (uncommitted changes, commits not pushed, design never built, reply not read, snoozed) and a default rule for sessions that match none of them. Each rule has three settings:

- **Old after.** How many days after its last turn a session counts as old. An imported session counts from its import until it is used.
- **Auto-delete.** On: an old session is deleted after a warning. Off: it waits for the person to review it.
- **Force delete.** Only for a rule with auto-delete off. It ends the wait a set number of days after the session turns old, at least one. Off by default, so a rule that asks for review waits for good unless the person chooses otherwise.

Settings shows the last two as one choice of three, since only three of their combinations mean anything: delete it, ask first, or ask and then delete anyway.

When a session matches several rules, the safest reading wins every time:

- It is old only once the longest matching period has passed.
- It is auto-deleted only if every matching rule has auto-delete on.
- It is force deleted only if every rule holding it for review has a deadline, and the latest deadline counts.

Nothing is deleted without a warning hour. Sessions that may go are gathered into one group, shown in the sidebar with a countdown, and deleted when it ends. A force delete deadline does not delete anything itself. It moves the session into the next countdown, so a deadline that is already in the past when it is set still gives the full hour.

The person can always step in. Pinned, open and running sessions are never old. Keeping a session from the countdown or the review holds it out of cleanup for a week, and a project or workspace snooze holds its sessions for as long as it runs. A workspace session is held by either one, whichever lasts longer. When either ends, the wait for review starts over, so keeping a session never hands it straight to the next sweep.

The app only acts on what git has told it. A session whose worktree could not be read is neither offered nor deleted. Worktrees are read again at the end of the countdown, and a session that gained a new reason to wait in that hour is spared unless that reason's rule also allows the deletion.

The force delete deadline is stored as extra days on top of "old after", not as a day of its own. Changing "old after" moves the deadline with it, so the gap of at least one day cannot be broken by editing either number.

Orphaned worktrees follow the default rule when the person opts in. A clean one joins the countdown. One with changes always waits for review and has no deadline.

`OldSessionSweep` is the only place that deletes a session nobody chose, and `CleanupRule` is the only place that decides whether it may.

Build output is a separate, lighter cleanup. Each worktree grows its own copy of what a build writes, often several gigabytes, long before its session is old enough to go. When the person picks a delay, the build output in a worktree is cleared once every session working in it has been quiet that long, and none is running or open. Only the output goes. The worktree, its branch and its changes stay, so the session carries on as before and only its next build is slower. It is off by default, because the cost of a full rebuild is the person's call.

Each kind of build output is named by the files that mark the project and the folders its tool writes: Gradle, Maven, Node, Rust and Swift. Shared download caches in the home folder are left alone, since they are not per worktree. A folder is only cleared when it is in a worktree the app made, sits beside a marker git tracks, is ignored by git, is a real folder rather than a link, and has not changed within the delay. That last check covers a build run by hand in the terminal, which the session never sees. There is no warning hour, since nothing that is cleared is lost.

## Consequences

- With the settings as shipped, the app never deletes work or anything unread on its own. That takes a deliberate switch per condition.
- Force delete can destroy work without a review. That is its purpose, so the app says it plainly: the sidebar shows those sessions in red with the time left, and each row carries the same mark.
- Every deletion is visible for at least an hour before it happens, and the sidebar count always matches the list behind it.
- Cleanup runs only while the app is open. A deadline that passes while it is closed takes effect, through the warning hour, the next time it runs.
- Deletion is not instant. A large backlog is cleared in groups, one countdown at a time.
- A new condition needs its own rule, and has to say which family it belongs to: work that would be lost, or something not looked at yet.
- There is no deadline for a single session. The only per-session controls are pinning and keeping.
- A new kind of build output is a list of markers and a list of folder names. It must be something its tool always makes again from the checkout, never a cache that holds the only copy of anything.

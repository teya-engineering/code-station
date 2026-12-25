# ADR 0022 - Git index refresh

## Context

The app reads git all the time: the Changes screen, the sidebar's marks, Explorer, and a session's totals after each tool call. These reads run with `GIT_OPTIONAL_LOCKS=0`, so they never take the index lock while the person's own git is working in the same repository.

That setting has a cost. Git's index keeps each file's size and modified time, so a status or a diff can tell a file is unchanged without reading it. When those times go out of date, as they do right after a checkout, git reads the files again to be sure, and a plain `git status` saves the fresh times for next time. With optional locks off, nothing is ever saved. A worktree the app made, where the person rarely runs git by hand, then stays slow for good. On a repository of about 2,000 files every status and diff took 200ms instead of 15ms, and opening Changes took well over a second instead of a third of one.

## Decision

**A slow status asks for one refresh of the index.** When a status takes 100ms or more, the app runs `git update-index --refresh` for that folder. This saves the fresh times, which is the same change a plain `git status` makes. Git only rewrites the index when a time actually changed, and the refresh never changes what is staged.

**It runs on its own, on the background lane.** The refresh never holds up the read that asked for it. It waits with the other git work that changes a checkout, which runs one job at a time.

**It gives way to the person's git.** If the index lock is held, the refresh fails without a word and leaves the lock alone. The next slow status tries again.

**A folder is refreshed at most once every ten minutes.** A very large repository is slow even with a fresh index, so a slow status there does not mean the times are out of date. The limit keeps the cost there to about one extra status every ten minutes.

**A slow status is the only trigger.** A new worktree is not refreshed when it is made, since that would delay every new session by a full pass over its files. Its first slow read catches it instead. There is no timer.

Every other read still only reads.

## Consequences

- Reads stay fast in every repository, including ones the person never runs git in.
- The app now writes to a repository's index. It is the same small write any `git status` makes, but a person's git can, rarely, find the lock held for the moment a refresh runs and stop with an "index.lock exists" error. Running the command again works.
- A tree's first slow read after a checkout is still slow. Only the reads after it are fast.
- The index file changes on disk after a refresh, which the sidebar's file watch sees as a change. That costs one extra read of the tree and cannot loop, since a read only refreshes when it is slow.
- `GitIndexRefresh` is the place to look.

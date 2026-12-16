# ADR 0017 - Explorer blame

## Context

The Explorer can show, beside each line of an open file, the commit that last wrote it. Resting on a line opens a card about that commit. A folder in the tree can show the last change to each of its rows.

All of this comes from git, and git is slow next to the things around it. A blame of a long file with a deep history can take a second. The editor, though, changes on every keystroke and scrolls on every frame. The column has to stay lined up with the text and stay true while the reader types, without asking git again each time.

The file on screen is also not always the file git knows. It may hold edits that are not saved yet, it may not be committed, or it may not be in a repository at all.

## Decision

Blame is read by running the `git` the reader has, like every other git read in the app. It is read once for a file and held in memory. Everything that happens between two reads is worked out by the app.

- **Git is asked for who wrote each line, not for the text.** The app already holds the text, so it asks for the form of blame that leaves the file's content out. A long file costs far less to read back.
- **The blame is of the file on disk.** Git compares the saved file with the last commit, so lines that are saved but not committed already come back as not committed.
- **Edits that are not saved are followed by the app.** When the reader types, the app compares the text it blamed with the text now in the editor and carries each line's commit across. A line that is new or changed is marked not committed at once. Git is not asked again until the file is saved or the working tree changes. `GitBlame` holds the read and this comparison.
- **The comparison has a size limit.** Past a few thousand changed lines in one stretch, the whole stretch is marked not committed instead of being matched line by line. Typing never waits on it.
- **A file git has never held is a new file, not an error.** Every line is marked new, and so is every line of a file in a repository with no commits. A file outside any repository has no blame: the app says why and turns blame off for it.
- **A commit's details are read only when asked for.** The column needs the author, the date and the subject, which come with the blame. The body, the size of the change and the file count are read the first time a card opens for that commit, then kept.
- **Blame belongs to an open file.** It is on or off per file, and closing the tab forgets both the choice and what was read. Nothing is written to disk and nothing is kept across launches.
- **A fresh read replaces the old one in place.** Blame is read again when the file is saved, reloaded or changed on disk, and when the working tree's status moves, such as after a commit. The column keeps what it shows until the new answer lands, so it does not blink.
- **A wait is only shown once it is noticed.** A read that comes back quickly shows no placeholder at all.
- **The last change to a folder's rows is one small read per row.** It is capped at a couple of hundred rows, and is dropped when the reader turns it off.
- **A link to the commit is only offered for GitHub.** The address is built from the repository's `origin`. Any other host gets no link, since the app does not know its address scheme.
- **A pull request is read from the commit's subject.** The app does not ask GitHub. A commit shows a pull request only when its subject names one, the way a squash merge or a merge commit does.

Blame is for source files in the code editor. The Markdown writing editor and file previews do not have it, and it always describes the working tree, never an older revision.

## Consequences

- Typing, scrolling and switching tabs never wait on git.
- While a file has unsaved edits, the column is the app's best match, not git's answer. A line that was moved a long way, or a large rewrite, can show as not committed until the file is saved.
- Blame costs memory for each open file that has it on, and is read again from nothing after the tab is closed.
- A commit made by a squash on another host, or one whose subject was edited, shows no pull request.
- Repositories on GitLab, Bitbucket and others get the card but no link to the commit.
- A very large folder only shows last changes for its first rows.
- Blame at an older revision, a full history view, and blame in the Markdown editor would each need a new decision here.

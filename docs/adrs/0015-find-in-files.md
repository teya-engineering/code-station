# ADR 0015 - Find in files

## Context

The Find dialog searches the text of every file in a project. It answers on each keystroke, so a search has to finish in a moment, even in a large project and even when the reader types something costly.

The reader can narrow a search three ways: by how the text is read (match case, whole words, or as a regular expression), and by which files are searched. Each of these adds a way for a search to be slow, wrong or confusing. A regular expression can be written so that one line takes minutes. A half-typed one is not valid at all. A filter that is still on from last time can hide the line the reader is looking for.

## Decision

The search runs inside the app, over text it has already read. It does not call out to `grep` or `rg`. The files are read once when the dialog opens, so each keystroke only searches memory, and the app does not depend on a tool the reader may not have.

- **Only text that can be shown is read.** Images, binaries, empty files and files too large for the editor are left out, and so is anything git ignores. There is a cap on how much text is held, and the dialog says when it was reached.
- **Results come in pages.** A search stops once it has a page of lines, and the next page is found when the reader scrolls to it. A common word in a large project costs the same as a rare one.
- **Plain text is found with a plain string search.** A regular expression is only built when whole words or pattern mode is on. The common case stays fast and cannot hit the limits below.
- **Patterns use `NSRegularExpression`, not Swift's `Regex`.** It works in the same UTF-16 offsets as the editor and the rest of the search, so a hit needs no conversion. It also reports back while it works, which is the only way to stop a match that is taking too long.
- **Each file has a time limit.** A file that uses it up is left early and the dialog says some files were skipped. One bad line cannot hold up the rest of the search. `FileTextMatcher` holds the limit.
- **A pattern that cannot be read is an answer, not an error.** The reader is usually still typing it. The dialog keeps the field and says what is wrong in plain words. The engine gives no reason of its own, so the app names the usual causes itself, such as a group or a set left open.
- **A pattern is matched one line at a time.** `^` and `$` mean the ends of a line, and a match never spans lines, because a result is a line.
- **A whole word is held to an edge only where the text has one.** A search for `EUR,` with whole words on still finds `EUR,`, since the comma has no word to end.
- **File filters are any-of.** A file is searched when it has one of the picked types or matches one of the picked names. Names take `*` and `?` and ignore case. There are no excludes.
- **The types on offer are counted from the files that were read.** A type the search cannot open is never offered. A type shows how many files have it, not how many matches, because matches are found a page at a time and a full count would mean searching everything.
- **Filters belong to the contents search.** Finding a file by name ignores them.
- **Filters are remembered while the project is open, along with the text and the mode.** They are not kept across launches. The dialog shows which filters are on and offers to reset them whenever a search comes back empty.

Find in the open file keeps its own simple rule: plain text, case ignored. It does not share these options.

## Consequences

- A search never hangs the dialog, whatever the reader types.
- A slow pattern can miss lines in the files it was stopped in. The dialog says so, but does not say which files.
- Patterns follow the ICU rules that `NSRegularExpression` uses. These differ in small ways from the rules in `grep`, `rg` and other editors.
- A match across more than one line cannot be found.
- The total number of matches is not known until the reader has scrolled to the end.
- A very large project is only searched up to the cap, and files past it are not found.
- The dialog and the find bar in the editor can give different answers for the same text, since only the dialog has options.
- Excludes, a folder scope and replace would each need a new decision here.

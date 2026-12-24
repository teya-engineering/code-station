# ADR 0021 - Troubleshoot endings

## Context

An agent that diagnoses a problem can stop for more than one reason. It found the cause. It stopped without one. It has a question. The person stopped it. The run broke. Each of these asks something different of the person, and a board that looks the same for all of them leaves them guessing what happened and what to do next. The way on must also be in one place: two filled buttons that do the same thing make the person stop and compare them.

## Decision

**Whenever the agent is not working, the board says how the run ended.** A card at the top of the Investigation step names the ending and holds the way on. While the agent works there is no card.

**There are five endings, read in a fixed order.** A question comes first, since a turn is being held open for the answer. A diagnosis comes next, however the last turn went: a follow-up that was stopped or broke leaves the report as the thing to read. Then an error, then a stop the person made. What is left is a run that stopped without a diagnosis, and the card quotes the agent's last reply.

**Each ending has one main action, and it is on screen once.** Read the diagnosis, Answer, Resume or Try again. The card holds it while the card is in view. The band at the top of the tab takes it when the card is scrolled away, folded or on another step. They never both show it.

**The ending is worked out, not stored.** The diagnosis and the reply come from the transcript, which stays the only record of a case, as in [ADR 0019](0019-troubleshoot-leads.md) and [ADR 0020](0020-diagnosis-block.md). Whether the person stopped the run or it broke comes from the runner, which keeps the outcome of the last turn only while the app runs. After a relaunch both read as a run that stopped without a diagnosis. The way on is the same, so the card is still right about what to do.

**Whether a report has been read is view state.** The app keeps, while it runs, which diagnosis was last on show. One written later is unread again. Drafting the fix is done from the report, so a diagnosis that was handed off has been read. None of this is saved: it only decides how loudly the app points at the report.

**The board never moves under the reader.** An ending that arrives while they are further down the board waits above them. A note says so, and the band takes the action. The card lands once they are back at the top. A landing is played once, and only for an ending the person sees happen, never for one read back from a transcript.

**Every place that names the state names the ending.** The conversation's tab, the session header and the sidebar row use the ending's own words. None of them says a case is done, since done does not say which of the five it was. `TroubleshootEnding` is the place to look.

## Consequences

- The person always sees why the agent stopped and the one thing to do next.
- After a relaunch a stop and an error are no longer told apart, and a report that was read reads as unread until the case is opened again.
- The sidebar names the ending only for a case whose conversation is already in memory, so the rail never loads a transcript to say it.
- A new way for a turn to end needs a place in the order, its own words and its own action, in the model and the tests together.

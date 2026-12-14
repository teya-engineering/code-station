# ADR 0015 - Hype mode

## Context

A long turn is hard to follow as text. The transcript lists every call in order, but it does not show at a glance where in the repository the agent is working, how far through its plan it is, or how the turn has gone so far.

Hype mode draws the same turn as a live map. A second view of the same thing can drift from the first: show a different outcome, hide a question, or lose the reader's place. A drawing that moves for minutes can also make the whole window slow.

## Decision

Hype mode is a second way to look at a turn, turned on from a seat on the conversation's header rail. It draws a stage in place of the transcript. Everything else on the page, and every other tab, stays as it is.

- **It is experimental and off by default.** A switch in the Experimental tab of Settings turns it on. While the switch is off, the seat, its key and the stage are all gone, and the transcript shows as usual.

- **The transcript is the source of truth.** The stage is worked out from the same messages and calls the transcript shows and keeps nothing of its own. It asks nothing new of the agent and changes nothing in the session. `HypeTurn` is the place to look.
- **The mode never hides what needs the person.** A permission ask is answered on the stage with the same card and the same answers as in the transcript. A failed call and the final answer are shown there too.
- **The transcript stays in place under the stage.** Turning the mode off shows it where it was left, with nothing rebuilt and nothing lost.
- **Replay is read only.** Going back to an earlier call is the same sum stopped sooner. It never rewinds the session.
- **The mode is kept per session, for as long as the app runs.** A session that was never switched over stays a transcript, and going to another session and back finds the stage as it was. It is not saved, so a fresh launch opens on text.
- **The stage follows the person's appearance.** It is paper in light and a dark room in dark, like every other pane, so turning the mode on never changes the look of the rest of the window.
- **Colour says the kind of work, not the agent.** Read, search, change, command, thinking and waiting each have a colour, shared by the core, the calls and the tape. A word always says the state too, so nothing is told by colour or motion alone.
- **The map and the tape are each one Core Animation drawing.** Their loops are played by the render server, not by a SwiftUI clock, so a turn that runs for minutes costs the window nothing between changes. Under Reduce Motion nothing moves on its own.
- **Folders are sectors.** Folders that every touched file shares are dropped and the next level down is drawn, so a repository with all its work under one folder is not a single slice. There are at most seven sectors. The rest share one, and files outside the project have their own.
- **Sub-agents are not drawn.** Only the calls at the top of the transcript's spine have a row and a block on the tape. Files a sub-agent touched count under the call that started it.
- **Transcript rows are not tracked at rest.** When the stage opens, the receipts in sight fly to their files. The rows say where they are only for one pass of layout after the click, so the transcript pays nothing for the mode while it is off.

## Consequences

- The two views cannot disagree, because there is one set of data and the stage only reads it.
- A new kind of call needs a kind, or it is drawn as "other". A new way for a turn to stop on the person must be answerable on the stage, or the mode would hide it.
- Every colour on the stage, including the map's Core Animation drawing, needs a light and a dark value, and the map has to be drawn again when the appearance changes.
- The transcript is still laid out while it is hidden, so the mode adds the cost of the stage on top of the transcript's own.
- The map gives no detail on swarm members or sub-agents. Drawing them is a separate decision.
- A file's place on the disc can move when a new folder is first touched, because sectors are sized by the files in them.

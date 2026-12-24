# ADR 0020 - Diagnosis block

## Context

A diagnosis has to end in something a person can act on and pass to someone else: the cause, what shows it, what was checked and dropped, and what to do next. Left as prose at the end of a long conversation, the answer is hard to find and hard to share, and the app cannot tell that the work is done. A troubleshooting session is also read-only, so it needs a clear point where the work moves from finding the cause to fixing it.

## Decision

**The agent ends a diagnosis with one `diagnosis` block.** It is a fenced block of JSON in the reply, like the evidence blocks in [ADR 0008](0008-evidence-blocks.md) and the leads in [ADR 0019](0019-troubleshoot-leads.md). It names the cause in one sentence, with a few sentences of detail, a short chain of figures that lead from the cause to the harm, what was ruled out, the next steps and how sure the agent is.

**Only the cause is required.** Every other part can be left out, and the report draws what is there. A block without a cause is not a diagnosis. An agent that writes no block at all has still answered: its reply stays in the conversation and the board keeps its evidence. Nothing else in Troubleshoot depends on the block being there.

**The block points at evidence and never copies it.** A figure in the chain, and a lead that was ruled out, name the evidence they rest on by the short name the agent gave that block. The report opens that evidence on the board. A name that matches nothing is dropped, and the figure still shows.

**The last block written is the answer.** An agent asked to look again writes a new diagnosis, which replaces the one before. Like the board, the report is worked out from the transcript and stored nowhere else.

**Next steps are for the person.** A step can carry a command, which the report offers to copy. The agent is told to give a command only when it is exact and safe to copy, and never to run it. One step can be marked as the fix: a change to the project's code.

**The app never moves the person to the report.** A diagnosis that lands says it is ready: on its stop on the track, and on a card at the top of the board that names the cause and holds the one button that opens the report. The person opens it when they choose. Having the report on show is what reads it. After that the track stops saying it is ready and the card folds to one row. A diagnosis written later is unread again. In the conversation the block is a short pointer to the report, with the same button, and never the report itself.

**The report is where read-only ends, and only with a confirm.** While a case is open the agent is told to change nothing, and the session shows that as a standing rule. Drafting the fix asks the person first and says what will change. It then opens the chat in the same session, marks in the transcript that read-only is off, and puts a request for the fix in the composer without sending it. Read-only is an instruction to the agent and not a sandbox, so the confirm marks a change in what the agent is asked to do.

**The report can be shared as text.** It is written out as Markdown from the block and the evidence it names, so it reads the same outside the app.

## Consequences

- A case ends in one page that names the cause, the evidence, what was ruled out and the next step.
- The app knows when a diagnosis is done without guessing from prose.
- The figures in the chain are the agent's own words. The app shows the evidence beside them but cannot check that they agree.
- An agent that ignores the read-only instruction is not stopped by the app.
- A change to the block must update the parser, the text the agent is told and the tests together. A field can be added, but not renamed or removed.

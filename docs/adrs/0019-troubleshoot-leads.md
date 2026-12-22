# ADR 0019 - Troubleshoot leads

## Context

An agent that diagnoses a problem follows several suspicions at once. In a plain conversation they are buried in prose: the person cannot see which ones are still open, which were dropped and why, or which chart speaks to which suspicion. Evidence with no claim over it is only a pile of charts. The person also needs to see the work while it runs, not just the answer at the end.

## Decision

**A suspicion is a lead, and the agent writes it down.** A lead is one thing that could explain the problem. The agent writes each one into its reply as a fenced `lead` block of JSON, as soon as it has the suspicion and before it checks it. A lead has a short id the agent makes up, a title, a state and one sentence of why. This is the same pattern as the evidence blocks in [ADR 0008](0008-evidence-blocks.md): the agent writes, and the app only draws.

**A lead has three states: checking, supported and ruled out.** A state word the app does not know reads as checking, since that is the state that claims the least. A lead that is ruled out stays on the board with its reason. What was checked and dropped is part of the answer.

**The agent changes a lead by writing it again.** A block with the same id replaces the one before it, so the last one written is how the lead stands. Nothing in a reply is edited after the fact.

**Evidence is filed under a lead by a tag on the evidence block.** A chart, trace or logs block can name the lead it speaks to, a short name of its own, and one line on what it shows. All three are optional fields on the block, so they follow the rule in ADR 0008 that the contract only grows by optional fields. Evidence that names no lead, or a lead nobody wrote, is shown under "Other findings" and is never hidden.

**The transcript is the only record.** The board is worked out from the replies each time it is drawn. The app stores no leads of its own, so the board and the conversation cannot disagree, and a session opened a month later shows the same board.

**The person cannot set a lead's state.** They can suggest a lead or ask about one, and both are messages to the agent. The agent writes a suggested lead down and checks it like any other. A state the person could set by hand would be a second record, and it would say something the evidence had not shown.

**Leads are optional.** An agent that writes none still gets its evidence on the board, all of it under "Other findings". The shape of the block is told to the agent as text with an example, and that text lives beside the parser. `TroubleshootBlocks` and `TroubleshootCase` are the places to look.

## Consequences

- The person sees where a diagnosis stands at any moment, and why each lead stands that way.
- The board is only as good as what the agent writes. An agent that skips the blocks gives a flat list of evidence.
- A lead's state is the agent's claim. The app can check the shape of a block but not whether the evidence supports it.
- Changing a lead costs a turn with the agent, even for a small correction.
- A change to the block must update the parser, the text the agent is told and the tests together. A field can be added, but not renamed or removed, since stored replies would stop reading.

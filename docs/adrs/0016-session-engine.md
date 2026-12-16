# ADR 0016 - Session engine

## Context

Sessions are driven from more than one place. The Mac's own window drives them, and so does a paired phone. People also want to run sessions on a bigger machine than their laptop, and later to share a workspace with other people. Each of these is a client that sends the same few commands: start a session, send a prompt, stop a turn, answer a question.

A command from another device can arrive late. The session may have been deleted, or the question it answers may already be settled. If every client checks for this in its own way, the clients drift apart, and a rule that holds on one can break on another.

## Decision

**One engine takes every session command.** `SessionEngine` is the single way in for starting a session, sending, stopping and answering. It acts only through the runner and the store, so a session behaves the same whichever client sent the command.

**The engine checks what is true about the session, and the client checks what is true about its own link.** The engine refuses a command for a session that is gone, a prompt with nothing in it, an answer to a question that is no longer waiting, and an answer of the wrong kind. A question needs every part answered, "always" is taken only when the agent offered it, and saying no fits any request, since that is also how a question is skipped. Limits that exist to protect a link, such as the size of a message from a phone or proof of pairing, stay with that client.

**A refusal is a sentence.** Each one says what went wrong in words a client can show as it is, and goes in the session log, so a command turned away leaves a trace even when the client shows nothing.

**The phone always uses the engine. The Mac uses it behind an experimental setting.** With the setting on, the Mac's chat sends, stops and answers through the engine, so the path a remote client will use is tried every day. With it off, the Mac calls the runner directly as before. Other places that send prompts, such as Design, the swarm band and Home, still call the runner.

## Consequences

- A rule about what a command may do is written once, and every client gets it.
- Running the Mac through the engine shows where its commands and a remote client's differ. A difference is fixed in the engine, not worked around in a client.
- Until every sender goes through the engine, a rule added there does not yet cover all of the Mac.
- The engine only takes commands. What a client reads back, such as the transcript and its updates, is still built by each client.
- The engine runs inside the app. Running it on another machine needs its own decision about transport, sign-in and where data lives, and [ADR 0004](0004-local-data-and-processes.md) changes when that happens.

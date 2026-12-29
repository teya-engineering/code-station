# ADR 0016 - Session engine

## Context

Sessions are driven from more than one place. The Mac's own window drives them, and so does a paired phone. People also want to run sessions on a bigger machine than their laptop, and later to share a workspace with other people. Each of these is a client that sends the same few commands (start a session, send a prompt, stop a turn, answer a question) and needs to see the session move while it works.

A command from another device can arrive late. The session may have been deleted, or the question it answers may already be settled. If every client checks for this in its own way, the clients drift apart, and a rule that holds on one can break on another.

## Decision

**One engine takes every session command.** `SessionEngine` is the single way in for starting a session, sending, stopping and answering. It acts only through the runner and the store, so a session behaves the same whichever client sent the command.

**The engine checks what is true about the session, and the client checks what is true about its own link.** The engine refuses a command for a session that is gone, a prompt with nothing in it, an answer to a question that is no longer waiting, and an answer of the wrong kind. A question needs every part answered, "always" is taken only when the agent offered it, and saying no fits any request, since that is also how a question is skipped. Limits that exist to protect a link, such as the size of a message from a phone or proof of pairing, stay with that client.

**The engine also sends what a client sees.** A client watches a conversation and gets all of it once, then only what moved: the header strip, the order of messages, the text a message gained, the tools that changed, the queue and the open question. A growing answer goes out as the text it gained, not the whole message again. Each watcher keeps small digests of what it was last sent, not a copy of the transcript, so a watcher costs the same however long the session grows. Before it builds anything, the engine checks a cheap marker of what could have changed, so an idle session costs almost nothing to watch. A watched conversation stays in memory until its last watcher leaves, and a watcher is told when its conversation is deleted.

**A refusal is a sentence.** Each one says what went wrong in words a client can show as it is, and goes in the session log, so a command turned away leaves a trace even when the client shows nothing.

**Every client outside the window speaks one protocol, handled in one place.** The phone and any other client send the same commands and get the same list of sessions and the same feed. One piece of code admits a client, keeps track of which session it has open, and turns its commands into engine calls. The only thing a link adds is how a client gets in.

**A waiting request can be answered from the list.** Each row in the list of sessions carries the request its session is waiting on, if any, and the list names the machine it came from. A client can answer that request without opening the session, so someone on a phone can clear several in a row. The engine still checks that the request is the one waiting, the same as an answer from inside the session.

**Other clients get in through a socket on the engine's own machine only.** In the app, an experimental setting opens a socket that listens on loopback, so nothing on the network can reach it. `station-engine` opens the same socket with no app around it (see [ADR 0018](0018-headless-engine.md)). A client on another machine reaches it through a tunnel it sets up itself, such as `ssh -L`, which already gives sign-in and encryption, so the app does not build its own. The client must send a token in its first message, and anything else is turned away and the socket closed. The token is made fresh each time the socket opens, so turning the setting off and on again shuts out everyone who had it. The app only shows it on screen. `station-engine` has no screen, so it writes it to a file only its account can read. The port is remembered, so a tunnel set up once keeps working across launches. Any number of clients can be in at once.

**Sign-in attempts are checked one at a time, and each wrong one costs a second.** This holds for the phone and the socket alike. The secrets are long enough that guessing them is not practical, so this is a second line of defence, not the main one. The wait is shared by the whole server, not kept per socket, so opening many sockets at once does not make guessing any faster. A wrong address or pairing code costs the same as a wrong secret, so the short part of a link cannot be guessed on its own first. Each socket gets one try. Only a few attempts may wait in line, and the rest are turned away as busy without being checked, which tells the sender nothing and keeps a flood of sockets from piling up.

**This Mac can also be a client of another machine's engine.** Another Mac that runs Code Station with its socket on, or any machine running `station-engine`, does the work, and this Mac shows its sessions on a page of their own and drives them through the same protocol. The app opens the SSH tunnel itself, so ssh must be able to sign in with a key or the agent, since there is nobody at a terminal to type a password. The host and address are kept for next time. The token is not, since the other side makes a new one each time its socket opens. The other Mac's sessions stay on that page rather than in the sidebar, so the sidebar only ever holds sessions this Mac owns. A client can also ask what a session has changed, and browse and read the files in the session's folder. The engine runs git on the Mac that owns the session and only hands out the diff of a file in that list. Files are named by their path inside the session's folder, and anything that leads out of it, by ".." or through a link, is turned away, as is git's own folder, which can hold credentials. So a client can read what the agent works on and nothing else on that machine. Only a client that asks gets these. The phone asks for what a session changed and the diff of a file, so a person can check the work before they answer, but it never browses the folder.

**A client on the socket can open a shell; the phone cannot.** A shell runs in the session's folder on the machine that owns it, and its output streams to the client as it arrives. A shell runs any command at all, with no permission prompt in the way. Anyone on the socket already signed in to that machine with SSH to open the tunnel, so a shell gives them nothing they did not have. The phone is only paired, so it is never offered one. A client has one shell at a time, and it is hung up when the client leaves the session or disconnects, so a client that goes away never leaves a shell running.

**The Mac's chat uses the engine, just like the phone.** The Mac's own chat sends, stops and answers through the engine, with no setting to turn it off, so the path a remote client uses is tried every day. Other places that send prompts, such as Design, the swarm band and Home, still call the runner.

## Consequences

- A rule about what a command may do is written once, and every client gets it.
- Running the Mac's chat through the engine shows where its commands and a remote client's differ. A difference is fixed in the engine, not worked around in a client.
- Until every sender goes through the engine, a rule added there does not yet cover all of the Mac.
- The feed carries the last 200 messages. A client that wants older ones has no way to ask yet.
- The feed's shape is what the phone reads today. Any new client reads the same shape, and a change to it is a change every client must follow.
- The Mac's own window still reads the store directly, not the feed. The feed is for clients that are not inside the app.
- Anyone with the address and the token can read and drive every session, much like someone at the keyboard. The socket has no notion of separate people or rights yet.
- The page for another machine shows the conversation, its tools and its open question, and sends prompts, stops and answers. It also shows what the session has changed and the files in its folder, read only, since edits go through the agent, and a shell in that folder. The shell is not the one in the other Mac's own terminal drawer, so neither side sees what the other types.
- Someone who keeps guessing also slows down the real phone, which waits in the same line. Nothing tells the two apart before the phone has proved itself.
- A client must be reachable over SSH, or sit on the same Mac, to connect. That suits one person with several machines, not a shared team server.
- The engine runs inside the app or inside `station-engine`, never both on one store at once. Where each keeps its data is in [ADR 0004](0004-local-data-and-processes.md).

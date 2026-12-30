import Foundation
import Observation

// Everything a client outside the app does once it has proved who it is: the list of
// projects and sessions, moving into a session and out again, the commands, and the
// session feed. The phone and the engine socket both hand their clients over to one of
// these, so the two speak the same protocol by construction. How a client proves itself,
// and whatever else a transport offers on the side, stays with the transport.
@MainActor
@Observable
package final class EngineClients {
    // Where a client was when it left, so a transport can put it back there.
    package struct Position: Equatable {
        package let openSession: UUID?
        package let conversation: RemoteCommand.Conversation

        package init(openSession: UUID?, conversation: RemoteCommand.Conversation) {
            self.openSession = openSession
            self.conversation = conversation
        }
    }

    // One client and the session it is reading, if any. A client on the list is reading
    // nothing.
    private struct Reader {
        package var openSession: UUID?
        package var conversation: RemoteCommand.Conversation = .main
        package var conversationID: UUID?
        package var watch: SessionFeed.Watch?
    }

    private let store: ProjectStore
    private let runner: SessionRunner
    private let engine: SessionEngine
    @ObservationIgnored private let send: (String, UUID) -> Void
    private var readers: [UUID: Reader] = [:]
    // The list each client was last sent, so one sitting on the list costs nothing until
    // something in it moves.
    @ObservationIgnored private var lists: [UUID: RemoteDirectory] = [:]
    // Making a session can take a while when git has to lay down a worktree, and a client
    // may have no way to show that its tap landed, so a second one is refused rather than run.
    @ObservationIgnored private var creating: Set<UUID> = []
    @ObservationIgnored private var ticking: Task<Void, Never>?
    // A client's shell, in the session it has open. A shell runs any command at all, so
    // only a transport whose clients could already sign in to this Mac offers one.
    private let opensShells: Bool
    @ObservationIgnored private var shells: [UUID: EngineShell] = [:]

    // After a client has been sent a whole conversation.
    @ObservationIgnored package var onSnapshot: (UUID) -> Void = { _ in }
    // After a client has gone back to the list.
    @ObservationIgnored package var onLeave: (UUID) -> Void = { _ in }
    // On every pass over the clients, for anything a transport checks on the same beat.
    @ObservationIgnored package var onRefresh: () -> Void = {}

    package init(store: ProjectStore, runner: SessionRunner, engine: SessionEngine, opensShells: Bool,
         send: @escaping (String, UUID) -> Void) {
        self.store = store
        self.runner = runner
        self.engine = engine
        self.opensShells = opensShells
        self.send = send
    }

    package var connections: [UUID] { Array(readers.keys) }

    package func isAdmitted(_ connectionID: UUID) -> Bool { readers[connectionID] != nil }

    package func isReading(_ sessionID: UUID) -> Bool {
        readers.values.contains { $0.openSession == sessionID }
    }

    package func openSession(of connectionID: UUID) -> UUID? { readers[connectionID]?.openSession }

    package func position(of connectionID: UUID) -> Position? {
        readers[connectionID].map { Position(openSession: $0.openSession, conversation: $0.conversation) }
    }

    // Takes a client that has proved itself. One coming back is put where it was, rather
    // than at the top of the list, as long as that session is still there.
    package func admit(_ connectionID: UUID, at position: Position? = nil) {
        readers[connectionID] = Reader()
        if let sessionID = position?.openSession, store.session(sessionID) != nil {
            let conversation = position?.conversation == .design
                && store.designConversation(for: sessionID) != nil
                ? RemoteCommand.Conversation.design : .main
            open(sessionID.uuidString, for: connectionID, conversation: conversation)
        } else {
            sendDirectory(to: connectionID, force: true)
        }
        startTicking()
    }

    // Lets go of everything kept for one client. Nil for one that was never admitted.
    @discardableResult
    package func remove(_ connectionID: UUID) -> Position? {
        guard let reader = readers.removeValue(forKey: connectionID) else { return nil }
        lists[connectionID] = nil
        creating.remove(connectionID)
        closeShell(of: connectionID)
        if let watch = reader.watch { engine.feed.stopWatching(watch) }
        if readers.isEmpty {
            ticking?.cancel()
            ticking = nil
        }
        return Position(openSession: reader.openSession, conversation: reader.conversation)
    }

    package func removeAll() {
        for connectionID in connections { remove(connectionID) }
    }

    package func handle(_ command: RemoteCommand, from connectionID: UUID) {
        guard let reader = readers[connectionID] else { return }
        switch command.type {
        case .authenticate:
            send(Self.error("That command is not supported."), connectionID)
        case .openConversation:
            if let mainID = reader.openSession {
                open(mainID.uuidString, for: connectionID, conversation: command.conversation ?? .main)
            }
        case .startDesign:
            guard openSession(of: connectionID, command: command) != nil,
                  let sessionID = readers[connectionID]?.openSession else { return }
            switch engine.startDesign(for: sessionID) {
            case .success: open(sessionID.uuidString, for: connectionID, conversation: .design)
            case .failure(let failure): send(Self.error(failure.message), connectionID)
            }
        case .implementDesign:
            guard openSession(of: connectionID, command: command) != nil,
                  let sessionID = readers[connectionID]?.openSession else { return }
            implementDesign(of: sessionID, notes: command.prompt, for: connectionID)
        case .openSession:
            open(command.sessionID, for: connectionID, conversation: command.conversation ?? .main)
        case .closeSession:
            leaveSession(connectionID)
        case .createSession:
            create(command, for: connectionID)
        case .resync:
            if let watch = reader.watch {
                engine.feed.resync(watch)
            } else {
                sendDirectory(to: connectionID, force: true)
            }
        case .sendPrompt:
            guard let sessionID = openSession(of: connectionID, command: command) else { return }
            let prompt = command.prompt?.trimmed ?? ""
            let uploads = command.attachments ?? []
            guard !prompt.isEmpty || !uploads.isEmpty, prompt.count <= 100_000 else {
                send(Self.error(prompt.count > 100_000 ? "That prompt is too long." : "Write a prompt first."),
                     connectionID)
                return
            }
            var attachments: [Attachment] = []
            for upload in uploads {
                guard let data = Data(base64Encoded: upload.data),
                      let attachment = Attachments.fromUpload(name: upload.name, data: data) else {
                    send(Self.error("\(upload.name) could not be saved on the Mac."), connectionID)
                    return
                }
                attachments.append(attachment)
            }
            report(engine.send(prompt, attachments: attachments, to: sessionID), to: connectionID)
        case .stopTurn:
            guard let sessionID = openSession(of: connectionID, command: command) else { return }
            report(engine.stop(sessionID, from: .remoteClient), to: connectionID)
        case .answerPermission:
            // A request on the list is answered where it waits, whichever session the
            // client has open, so it does not have to open the session first.
            if let named = command.sessionID, named != reader.openSession?.uuidString {
                answerFromList(command, sessionID: named, connectionID: connectionID)
                return
            }
            guard let sessionID = openSession(of: connectionID, command: command) else { return }
            answer(command, sessionID: sessionID, connectionID: connectionID)
        case .readChanges:
            guard let sessionID = openSession(of: connectionID, command: command) else { return }
            reply(to: connectionID, about: sessionID) { await $0.changes(of: sessionID) }
        case .readDiff:
            guard let sessionID = openSession(of: connectionID, command: command) else { return }
            guard let path = command.path, !path.isEmpty else {
                send(Self.error("Say which file to read."), connectionID)
                return
            }
            reply(to: connectionID, about: sessionID) { await $0.diff(of: path, in: sessionID) }
        case .readFolder:
            guard let sessionID = openSession(of: connectionID, command: command) else { return }
            let path = command.path ?? ""
            reply(to: connectionID, about: sessionID) { await $0.folder(at: path, in: sessionID) }
        case .readFile:
            guard let sessionID = openSession(of: connectionID, command: command) else { return }
            let path = command.path ?? ""
            reply(to: connectionID, about: sessionID) { await $0.file(at: path, in: sessionID) }
        case .openTerminal:
            guard opensShells else {
                send(Self.error("That command is not supported."), connectionID)
                return
            }
            guard openSession(of: connectionID, command: command) != nil,
                  let sessionID = readers[connectionID]?.openSession else { return }
            openShell(in: sessionID, for: connectionID, columns: command.columns, rows: command.rows)
        case .terminalInput:
            guard let shell = shells[connectionID], let text = command.data,
                  text.count <= Self.inputLimit, let data = Data(base64Encoded: text) else { return }
            shell.write(data)
        case .resizeTerminal:
            shells[connectionID]?.resize(columns: Self.clamp(command.columns, 80), rows: Self.clamp(command.rows, 24))
        case .closeTerminal:
            closeShell(of: connectionID)
        }
    }

    // A read runs git, which takes a moment, so the answer is only sent if the client is
    // still in the session it asked about.
    private func reply<Answer: Encodable>(
        to connectionID: UUID, about sessionID: UUID,
        _ read: @escaping (SessionEngine) async -> Result<Answer, SessionEngine.Failure>
    ) {
        Task { @MainActor in
            let result = await read(engine)
            guard let reader = readers[connectionID],
                  (reader.conversationID ?? reader.openSession) == sessionID else { return }
            switch result {
            case .success(let answer):
                if let text = Self.encode(answer) { send(text, connectionID) }
            case .failure(let failure):
                send(Self.error(failure.message), connectionID)
            }
        }
    }

    // The session a command that speaks to a session lands in. Nothing of the kind can run
    // from the list, so a client on the list is told so, and one whose session has gone is
    // moved off it.
    private func openSession(of connectionID: UUID, command: RemoteCommand) -> UUID? {
        guard let reader = readers[connectionID],
              let sessionID = reader.conversationID ?? reader.openSession else {
            send(Self.error("Open a session first."), connectionID)
            return nil
        }
        guard command.conversation ?? .main == reader.conversation,
              command.sessionID == nil || command.sessionID == reader.openSession?.uuidString else {
            send(Self.error("The conversation changed. Try again."), connectionID)
            return nil
        }
        guard store.session(sessionID) != nil else {
            sessionVanished(connectionID)
            return nil
        }
        return sessionID
    }

    private func answer(_ command: RemoteCommand, sessionID: UUID, connectionID: UUID) {
        let answer: PermissionAnswer? = switch command.answer {
        case .allowOnce?: .allowOnce
        case .allowAlways?: .allowAlways
        case .deny?: .deny
        case .answers?: .answers(command.answers ?? [:])
        case nil: nil
        }
        guard let answer, let requestID = command.requestID else {
            send(Self.error("That answer is not valid for this question."), connectionID)
            return
        }
        let reason = command.prompt.flatMap { $0.count <= 100_000 ? $0.trimmed : nil }
        report(engine.answer(requestID, with: answer, reason: reason, in: sessionID), to: connectionID)
    }

    // A session's request can wait in its Design conversation as well as its own, so the
    // answer goes to whichever of the two is asking it.
    private func answerFromList(_ command: RemoteCommand, sessionID: String, connectionID: UUID) {
        guard let id = UUID(uuidString: sessionID), store.session(id) != nil else {
            send(Self.error("That session is no longer available."), connectionID)
            return
        }
        let asking = [id, store.designCompanions[id]?.id].compactMap { $0 }
            .first { runner.question($0)?.id == command.requestID }
        guard let asking else {
            send(Self.error("That question is no longer waiting for an answer."), connectionID)
            return
        }
        answer(command, sessionID: asking, connectionID: connectionID)
    }

    // The build runs in the session's main conversation, so a client that started it from
    // the Design conversation is taken there to watch it begin, as the Mac does.
    private func implementDesign(of sessionID: UUID, notes: String?, for connectionID: UUID) {
        Task { @MainActor in
            let result = await engine.implementDesign(for: sessionID, notes: notes)
            guard readers[connectionID]?.openSession == sessionID else { return }
            switch result {
            case .success:
                open(sessionID.uuidString, for: connectionID, conversation: .main)
            case .failure(let failure):
                send(Self.error(failure.message), connectionID)
            }
        }
    }

    private func report(_ result: Result<Void, SessionEngine.Failure>, to connectionID: UUID) {
        if case .failure(let failure) = result {
            send(Self.error(failure.message), connectionID)
        }
    }

    // MARK: - Shells

    // Room for a long paste, while a runaway client still cannot hand the shell gigabytes.
    private static let inputLimit = 4 << 20

    private static func clamp(_ value: Int?, _ fallback: Int) -> Int {
        min(max(value ?? fallback, 1), 1000)
    }

    // A client has one shell at a time. Opening another hangs up the first, so a client
    // that lost track of its shell cannot leave one running here.
    private func openShell(in sessionID: UUID, for connectionID: UUID, columns: Int?, rows: Int?) {
        closeShell(of: connectionID)
        let folder: String
        switch engine.shellFolder(for: sessionID) {
        case .failure(let failure):
            send(Self.error(failure.message), connectionID)
            return
        case .success(let path):
            folder = path
        }
        let session = sessionID.uuidString
        let shell = EngineShell(sessionID: sessionID) { [weak self] data in
            guard let text = Self.encode(RemoteTerminalOutput(sessionID: session, data: data.base64EncodedString())) else { return }
            self?.send(text, connectionID)
        } onExit: { [weak self] status in
            guard let self else { return }
            if let text = Self.encode(RemoteTerminalExit(sessionID: session, status: status)) {
                send(text, connectionID)
            }
            if shells[connectionID]?.sessionID == sessionID { shells[connectionID] = nil }
        }
        do {
            try shell.start(in: folder, columns: Self.clamp(columns, 80), rows: Self.clamp(rows, 24))
            shells[connectionID] = shell
        } catch {
            send(Self.error(error.localizedDescription), connectionID)
        }
    }

    private func closeShell(of connectionID: UUID) {
        shells.removeValue(forKey: connectionID)?.stop()
    }

    // MARK: - Moving between sessions

    private func open(_ sessionID: String?, for connectionID: UUID,
                      conversation: RemoteCommand.Conversation = .main) {
        guard var reader = readers[connectionID] else { return }
        guard let id = sessionID.flatMap(UUID.init(uuidString:)),
              let session = store.session(id) else {
            send(Self.error("That session is no longer available."), connectionID)
            return
        }
        let target = conversation == .main ? session : store.designConversation(for: id)
        guard let target else {
            send(Self.error("There is no Design conversation for this session."), connectionID)
            return
        }
        if reader.openSession == id, reader.conversationID == target.id, let watch = reader.watch {
            engine.feed.resync(watch)
            return
        }

        // The feed keeps the transcript in memory while it is watched, so it moves with the
        // client rather than piling up one session at a time. A shell stays with the
        // session it was opened in.
        if let watch = reader.watch { engine.feed.stopWatching(watch) }
        if reader.openSession != id { closeShell(of: connectionID) }
        reader.openSession = id
        reader.conversation = conversation
        reader.conversationID = target.id
        reader.watch = nil
        readers[connectionID] = reader
        lists[connectionID] = nil
        // The snapshot is delivered before the watch comes back, which is why the reader
        // already names the conversation it is for.
        let watch = engine.feed.watch(target.id) { [weak self] event in
            self?.deliver(event, to: connectionID)
        }
        readers[connectionID]?.watch = watch
    }

    private func deliver(_ event: SessionFeed.Event, to connectionID: UUID) {
        guard let reader = readers[connectionID] else { return }
        switch event {
        case .snapshot(let snapshot):
            guard let sessionID = reader.openSession ?? reader.conversationID,
                  let text = Self.encode(RemoteSnapshot(sessionID: sessionID.uuidString,
                                                        conversation: reader.conversation,
                                                        header: snapshot.header,
                                                        messages: snapshot.messages,
                                                        queued: snapshot.queued,
                                                        permission: snapshot.permission)) else { return }
            send(text, connectionID)
            onSnapshot(connectionID)
        case .update(let update):
            guard let text = Self.encode(update) else { return }
            send(text, connectionID)
        case .ended:
            readers[connectionID]?.watch = nil
            sessionVanished(connectionID)
        }
    }

    private func leaveSession(_ connectionID: UUID, because message: String? = nil) {
        guard var reader = readers[connectionID] else { return }
        if let message { send(Self.error(message), connectionID) }
        if let watch = reader.watch { engine.feed.stopWatching(watch) }
        closeShell(of: connectionID)
        reader.openSession = nil
        reader.conversationID = nil
        reader.conversation = .main
        reader.watch = nil
        readers[connectionID] = reader
        onLeave(connectionID)
        sendDirectory(to: connectionID, force: true)
    }

    // The session went away under the client, so it falls back to the list.
    private func sessionVanished(_ connectionID: UUID) {
        leaveSession(connectionID, because: "This session is no longer available.")
    }

    private func create(_ command: RemoteCommand, for connectionID: UUID) {
        let workspaceID = command.workspaceID.flatMap(UUID.init(uuidString:))
        let projectID = command.projectID.flatMap(UUID.init(uuidString:))
        guard workspaceID != nil || projectID != nil else {
            send(Self.error(command.workspaceID == nil
                            ? "That project is no longer available." : "That workspace is no longer available."),
                 connectionID)
            return
        }
        let prompt = command.prompt?.trimmed ?? ""
        guard prompt.count <= 100_000 else {
            send(Self.error("That prompt is too long."), connectionID)
            return
        }
        guard creating.insert(connectionID).inserted else { return }

        Task { @MainActor in
            defer { creating.remove(connectionID) }
            let worktree = command.worktree == true
            let mode = command.mode ?? .chat
            let created: Result<ChatSession, SessionEngine.Failure>
            if let workspaceID {
                created = await engine.createSession(inWorkspace: workspaceID, worktree: worktree, mode: mode, prompt: prompt)
            } else if let projectID {
                created = await engine.createSession(in: projectID, worktree: worktree, mode: mode, prompt: prompt)
            } else {
                return
            }
            switch created {
            case .success(let created):
                guard readers[connectionID] != nil else { return }
                open(created.id.uuidString, for: connectionID)
            case .failure(let failure):
                send(Self.error(failure.message), connectionID)
            }
        }
    }

    // MARK: - Keeping clients current

    private func startTicking() {
        guard ticking == nil else { return }
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                do {
                    try await Task.sleep(for: .milliseconds(150))
                } catch {
                    return
                }
            }
        }
    }

    // The feed keeps a client's open conversation current. This keeps the list current for
    // clients on it, and moves a client off a session that has gone. A Design conversation's
    // session can go on its own, which ends the reading too.
    package func refresh() {
        onRefresh()
        for (connectionID, reader) in readers {
            guard let mainID = reader.openSession else {
                sendDirectory(to: connectionID, force: false)
                continue
            }
            if store.session(mainID) == nil { sessionVanished(connectionID) }
        }
    }

    // MARK: - The list

    private func sendDirectory(to connectionID: UUID, force: Bool) {
        guard readers[connectionID] != nil else { return }
        let next = directory()
        guard force || lists[connectionID] != next else { return }
        guard let text = Self.encode(next) else { return }
        lists[connectionID] = next
        send(text, connectionID)
    }

    // Every project and workspace, grouped the way the rail groups them: a place, then the
    // sessions that have run in it, newest first. A workspace with no member works in a
    // folder that is not in the project list, so its sessions are only reachable through
    // the workspace.
    private func directory() -> RemoteDirectory {
        var rows: [UUID: [RemoteSessionRow]] = [:]
        for session in store.sidebarSessions.sorted(by: { $0.lastActivity > $1.lastActivity }) {
            let place = session.workspaceID.flatMap(store.workspace)?.id ?? session.projectID
            rows[place, default: []].append(row(session))
        }

        let places = store.projects.map { project in
            RemoteProject(id: project.id.uuidString,
                          kind: .project,
                          name: project.name,
                          path: project.collapsedPath,
                          tint: ProjectWheel.hex(for: project.name),
                          tintInk: ProjectWheel.hex(for: project.name, ink: true),
                          isGit: project.isGitRepository,
                          isMissing: store.isMissing(project),
                          sessions: rows[project.id] ?? [])
        } + store.workspaces.map { workspace in
            let members = workspace.projectIDs.compactMap(store.project)
            let lead = workspace.leadProjectID.flatMap(store.project)
            return RemoteProject(id: workspace.id.uuidString,
                                 kind: .workspace,
                                 name: workspace.name,
                                 path: lead?.collapsedPath ?? "",
                                 tint: ProjectWheel.hex(for: workspace.name),
                                 tintInk: ProjectWheel.hex(for: workspace.name, ink: true),
                                 isGit: members.contains(where: \.isGitRepository),
                                 isMissing: members.contains(where: store.isMissing),
                                 sessions: rows[workspace.id] ?? [])
        }

        let ordered = places.sorted { first, second in
            let left = first.sessions.first?.lastActivity ?? .distantPast
            let right = second.sessions.first?.lastActivity ?? .distantPast
            guard left != right else {
                return first.name.localizedCaseInsensitiveCompare(second.name) == .orderedAscending
            }
            return left > right
        }
        return RemoteDirectory(host: Self.machineName, projects: ordered)
    }

    // The name in the Mac's sharing settings, such as "Daniel's MacBook Pro". Read once,
    // since the list is built many times a second while a client watches it.
    private static let machineName: String? = {
        #if os(macOS)
        return Host.current().localizedName
        #else
        return ProcessInfo.processInfo.hostName
        #endif
    }()

    private func row(_ session: ChatSession) -> RemoteSessionRow {
        let live = LiveConversation.id(of: session.id, store: store, runner: runner)
        let branch = session.worktreeBranch ?? session.sessionProjects?.compactMap(\.worktreeBranch).first
        let project = store.project(session.projectID)?.name
        return RemoteSessionRow(
            id: session.id.uuidString,
            title: session.title,
            agent: session.agent.title,
            workspace: session.workspaceID.flatMap(store.workspace)?.name,
            branch: branch,
            state: SessionTone(session.id, store: store, runner: runner).word,
            conversation: live == session.id ? .main : .design,
            kind: RemoteSessionKind(session),
            lastActivity: session.lastActivity,
            added: session.summary.added,
            removed: session.summary.removed,
            request: runner.question(live).map {
                RemotePermission($0, runsIn: [project, branch].compactMap { $0 }.joined(separator: " / "))
            },
            since: runner.turnStarted(live))
    }

    // MARK: - Messages

    package static func encode(_ value: some Encodable) -> String? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .withoutEscapingSlashes
        guard let data = try? encoder.encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    package static func error(_ message: String, code: String = "commandFailed") -> String {
        let data = try? JSONEncoder().encode(RemoteError(message: message, code: code))
        return data.flatMap { String(data: $0, encoding: .utf8) }
            ?? #"{"type":"error","message":"The command failed."}"#
    }
}

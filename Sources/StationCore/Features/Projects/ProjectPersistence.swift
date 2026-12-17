import Foundation

package struct ProjectPersistence: Sendable {
    package let storeURL: URL
    package let files: PersistentFileClient

    package init(storeURL: URL, files: PersistentFileClient) {
        self.storeURL = storeURL
        self.files = files
    }
    // A removal must run after every queued write, including writes from another store
    // that has opened the same index.
    private static let queue = DispatchQueue(label: "com.teya.code-station.project-store-writes")

    package struct Index: Codable, Sendable {
        package var projects: [Project]
        package var sessions: [ChatSession]
        // Optional so an index written before workspaces existed still decodes.
        package var workspaces: [ProjectWorkspace]?
        // Folders that workspaces hold without them being projects, and the folders made
        // for workspaces with no project. Kept apart from `projects` so nothing that
        // lists projects has to leave them out.
        package var folders: [Project]?
        // Written by an earlier version, which kept what was open in this file. It is a
        // preference now, so these are only read, to carry that choice over once.
        package var selectedSessionID: UUID?
        package var selectedProjectID: UUID?

        package init(projects: [Project], sessions: [ChatSession], workspaces: [ProjectWorkspace]? = nil, folders: [Project]? = nil, selectedSessionID: UUID? = nil, selectedProjectID: UUID? = nil) {
            self.projects = projects
            self.sessions = sessions
            self.workspaces = workspaces
            self.folders = folders
            self.selectedSessionID = selectedSessionID
            self.selectedProjectID = selectedProjectID
        }
    }

    // The conversations an index from before transcript files carries inside its
    // sessions, by session. An index without any is not decoded a second time.
    package static func inlineTranscripts(in index: Data) throws -> [UUID: [ChatMessage]] {
        struct Legacy: Decodable {
            struct Session: Decodable {
                let id: UUID
                let messages: [ChatMessage]?
            }
            let sessions: [Session]
        }
        guard index.range(of: Data(#""messages""#.utf8)) != nil else { return [:] }
        let legacy = try PersistentFile.makeDecoder().decode(Legacy.self, from: index)
        var found: [UUID: [ChatMessage]] = [:]
        for session in legacy.sessions {
            if let messages = session.messages, !messages.isEmpty { found[session.id] = messages }
        }
        return found
    }

    package struct PendingTranscript: Sendable {
        package let sessionID: UUID
        package let revision: Int
        package let messages: [ChatMessage]
        package let projectPath: String
        package let url: URL

        package init(sessionID: UUID, revision: Int, messages: [ChatMessage], projectPath: String, url: URL) {
            self.sessionID = sessionID
            self.revision = revision
            self.messages = messages
            self.projectPath = projectPath
            self.url = url
        }
    }

    package struct PendingIndex: Sendable {
        package let revision: Int
        package let value: Index

        package init(revision: Int, value: Index) {
            self.revision = revision
            self.value = value
        }
    }

    package struct WriteCompletion: Sendable {
        package struct Summary: Sendable {
            package let revision: Int
            package let value: SessionSummary

            package init(revision: Int, value: SessionSummary) {
                self.revision = revision
                self.value = value
            }
        }

        package let generation: Int
        package var transcriptSuccesses: [UUID: Int] = [:]
        package var summaries: [UUID: Summary] = [:]
        package var transcriptFailures: [String] = []
        package var indexRevision: Int?
        package var indexSucceeded = false
        package var indexFailure: String?
        package var blockedFailures: [String] = []

        package var failures: [String] {
            blockedFailures + transcriptFailures + [indexFailure].compactMap { $0 }
        }
    }

    package struct Batch: Sendable {
        package let generation: Int
        package let transcripts: [PendingTranscript]
        package let index: PendingIndex?
        package let blockedFailures: [String]

        package init(generation: Int, transcripts: [PendingTranscript], index: PendingIndex?, blockedFailures: [String]) {
            self.generation = generation
            self.transcripts = transcripts
            self.index = index
            self.blockedFailures = blockedFailures
        }
    }

    package func writeAndWait(_ batch: Batch) -> WriteCompletion {
        Self.queue.sync { writeContents(batch) }
    }

    // Takes its place on the queue before it returns, so a removal the caller makes next
    // always runs after this write and is not undone by it.
    package func write(_ batch: Batch, completion: @escaping @Sendable (WriteCompletion) -> Void) {
        Self.queue.async { completion(writeContents(batch)) }
    }

    private func writeContents(_ batch: Batch) -> WriteCompletion {
        var completion = WriteCompletion(generation: batch.generation,
                                         blockedFailures: batch.blockedFailures)
        // Only this app reads the transcripts back, so they skip the pretty
        // formatting; the index stays readable for a human poking at it.
        let transcriptEncoder = JSONEncoder()
        transcriptEncoder.outputFormatting = .withoutEscapingSlashes
        transcriptEncoder.dateEncodingStrategy = .iso8601
        for transcript in batch.transcripts {
            let summary = SessionSummary.of(transcript.messages,
                                            projectPath: transcript.projectPath)
            do {
                let data = try transcriptEncoder.encode(transcript.messages)
                try files.write(data, transcript.url)
                completion.transcriptSuccesses[transcript.sessionID] = transcript.revision
                completion.summaries[transcript.sessionID] = WriteCompletion.Summary(
                    revision: transcript.revision, value: summary)
            } catch {
                completion.transcriptFailures.append(
                    PersistentFile.saveMessage(for: transcript.url, error: error))
            }
        }
        guard let pendingIndex = batch.index else { return completion }
        completion.indexRevision = pendingIndex.revision
        guard completion.transcriptFailures.isEmpty else {
            completion.indexFailure = "The project index was not saved because a transcript could not be saved."
            return completion
        }
        do {
            var value = pendingIndex.value
            for (sessionID, summary) in completion.summaries {
                guard let i = value.sessions.firstIndex(where: { $0.id == sessionID }) else {
                    continue
                }
                value.sessions[i].summary = summary.value
            }
            let data = try PersistentFile.makeEncoder().encode(value)
            try files.write(data, storeURL)
            completion.indexSucceeded = true
        } catch {
            completion.indexFailure = PersistentFile.saveMessage(for: storeURL, error: error)
        }
        return completion
    }

    package func readTranscript(at url: URL) async -> TranscriptRead {
        await withCheckedContinuation { continuation in
            Self.queue.async { continuation.resume(returning: readTranscriptContents(at: url)) }
        }
    }

    package func importTranscript(_ transcript: PendingTranscript) async -> Result<SessionSummary, PersistenceFailure> {
        await withCheckedContinuation { continuation in
            Self.queue.async {
                let result = writeContents(Batch(generation: 0, transcripts: [transcript],
                                                 index: nil, blockedFailures: []))
                if let summary = result.summaries[transcript.sessionID]?.value {
                    continuation.resume(returning: .success(summary))
                } else {
                    continuation.resume(returning: .failure(PersistenceFailure(
                        message: result.failures.joined(separator: "\n"))))
                }
            }
        }
    }

    package func conversationIDs(at url: URL) async -> Set<String>? {
        await withCheckedContinuation { continuation in
            Self.queue.async {
                let read = readTranscriptContents(at: url)
                guard read.error == nil else { continuation.resume(returning: nil); return }
                let ids = read.messages.compactMap(\.checkpoint).flatMap { checkpoint in
                    [(AgentKind.claudeCode, checkpoint.claudeSessionID), (.codex, checkpoint.codexSessionID), (.copilot, checkpoint.copilotSessionID), (.kiro, checkpoint.kiroSessionID), (.opencode, checkpoint.opencodeSessionID)]
                        .compactMap { agent, id in id.map { ImportedSessionOrigin.key(agent: agent, sessionID: $0) } }
                }
                continuation.resume(returning: Set(ids))
            }
        }
    }

    package func readTranscriptAndWait(at url: URL) -> TranscriptRead {
        Self.queue.sync { readTranscriptContents(at: url) }
    }

    package func removeTranscript(at url: URL) -> Result<Void, PersistenceFailure> {
        Self.queue.sync {
            do {
                try files.removeIfPresent(url)
                return .success(())
            } catch {
                return .failure(PersistenceFailure(
                    message: "The transcript at \(url.path) could not be deleted: \(error.localizedDescription)"))
            }
        }
    }

    package func removeTranscriptInBackground(at url: URL) async -> Result<Void, PersistenceFailure> {
        await Task.detached { removeTranscript(at: url) }.value
    }

    package func writeRemovalJournal(_ data: Data, to url: URL) throws {
        try Self.queue.sync { try files.write(data, url) }
    }

    package struct TranscriptRead: Sendable {
        package var messages: [ChatMessage] = []
        package var error: String?
    }

    private func readTranscriptContents(at url: URL) -> TranscriptRead {
        do {
            guard let data = try files.readIfPresent(url) else { return TranscriptRead() }
            let messages = try PersistentFile.makeDecoder().decode([ChatMessage].self, from: data)
            return TranscriptRead(messages: messages)
        } catch let error as DecodingError {
            return TranscriptRead(error: PersistentFile.decodeMessage(for: url, error: error))
        } catch {
            return TranscriptRead(error: PersistentFile.loadMessage(for: url, error: error))
        }
    }
}

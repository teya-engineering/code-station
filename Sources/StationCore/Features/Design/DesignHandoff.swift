import Foundation

@MainActor
package enum DesignHandoffLifecycle {
    package struct Failure: Error, Equatable {
        package let title: String
        package let message: String

        package init(title: String, message: String) {
            self.title = title
            self.message = message
        }
    }

    package static func sourceRevisions(for session: ChatSession,
                                store: ProjectStore) async -> [String: String] {
        var revisions: [String: String] = [:]
        for checkout in store.checkoutProjects(for: session) {
            guard let project = store.project(checkout.projectID) else { continue }
            let path = checkout.worktreePath ?? project.path
            if let revision = await GitRevision.head(at: path) {
                revisions[project.id.uuidString] = revision
            }
        }
        return revisions
    }

    package static func startImplementation(_ designSessionID: UUID, revision: DesignRevision,
                                    additionalContext: String? = nil,
                                    settings: DesignImplementationSettings? = nil,
                                    store: ProjectStore, runner: SessionRunner)
        -> Result<Void, Failure> {
        let title = "Could not start implementation"
        let implementationID: UUID
        if let settings {
            guard runner.catalog.isAvailable(settings.agent) else {
                return .failure(Failure(title: title, message: "\(settings.agent.title) is unavailable. Choose another agent or install it in Settings."))
            }
            if let sourceID = store.session(designSessionID)?.designSourceSessionID,
               runner.state(sourceID).isBusy {
                return .failure(Failure(title: title, message: "Wait for the existing coding session to finish before implementing."))
            }
        }
        switch store.beginImplementation(designSessionID, revisionID: revision.id, settings: settings) {
        case .success(let sessionID):
            implementationID = sessionID
        case .failure(let failure):
            return .failure(Failure(title: title, message: failure.message))
        }
        guard let implementation = store.session(implementationID) else {
            return .failure(Failure(title: title,
                                    message: "The implementation session is no longer available."))
        }
        let context = additionalContext?.trimmed
        var notice = "Implementation started from \(revision.title). Return to the Design tab to refine it and send updates."
        if let context, !context.isEmpty {
            notice += "\n\nAdditional context:\n\(context)"
        }
        store.append(ChatMessage(role: .system, text: notice), to: implementationID)
        runner.sendAppCommand(
            implementationPrompt(revision, additionalContext: context),
            attachments: store.implementationReferenceAttachments(for: implementation),
            sessionID: implementationID)
        store.selectSession(implementationID)
        return .success(())
    }

    package static func sendLatestDesign(to implementationID: UUID,
                                 store: ProjectStore, runner: SessionRunner)
        -> Result<DesignRevision, Failure> {
        switch store.syncDesignReference(for: implementationID) {
        case .failure(let failure):
            return .failure(Failure(title: "Could not update the Design reference",
                                    message: failure.message))
        case .success(let revision):
            guard let implementation = store.session(implementationID) else {
                return .failure(Failure(title: "Could not update the Design reference",
                                        message: "The coding session is no longer available."))
            }
            store.append(ChatMessage(
                role: .system,
                text: "The implementation reference was updated to \(revision.title)."),
                to: implementationID)
            runner.sendAppCommand(
                """
                Review the updated \(revision.title) reference. Find what changed in how it \
                looks and behaves, and bring the implementation to match those changes in \
                full, including their detail, states, and motion. Preserve behavior outside \
                them. Before finishing, compare only the changed parts side by side with \
                the updated Design, fix what differs in one round, then run the relevant \
                tests and say what still differs.
                """,
                attachments: store.implementationReferenceAttachments(for: implementation),
                sessionID: implementationID)
            return .success(revision)
        }
    }

    package static func implementationPrompt(_ revision: DesignRevision,
                                     additionalContext: String? = nil) -> String {
        let base = """
        Implement the scoped change represented by the approved \(revision.title) in the \
        production application. Inspect the current implementation, read the attached \
        handoff, and open the Design screens the change touches in a browser to see their \
        states and motion. \
        The Design sets both how much of the product changes and how the changed part looks \
        and behaves. Preserve behavior, structure, screens, and content outside that change. \
        Anything omitted from the Design remains unchanged. Do not rebuild or replace an \
        existing application, page, or feature unless the user or handoff explicitly asks \
        for that scope.

        Inside the change, build the Design in full: its layout, spacing, type, colour, \
        wording, artwork, states, motion, and small details. Reuse the project's existing \
        components, tokens, patterns, and architecture where they can produce that result, \
        and extend them or build what is missing where they cannot. Do not simplify the \
        Design or leave parts of it out. Resolve implementation details from the real code \
        and cover accessibility behavior. Before finishing, run the product, compare it \
        side by side with the Design in the same states, fix what differs in one round, \
        and run the relevant tests. Say what still differs from the Design and why.
        """
        guard let context = additionalContext?.trimmed, !context.isEmpty else { return base }
        return """
        \(base)

        Additional implementation context from the user:

        \(context)
        """
    }
}

package enum GitRevision {
    package static func head(at path: String) async -> String? {
        guard let tool = Git.tool() else { return nil }
        return await Git.offMain {
            let result = Git.run(
                tool, ["rev-parse", "--verify", "HEAD"], in: URL(fileURLWithPath: path))
            guard result.ok, !result.text.isBlank else { return nil }
            return result.text.trimmed
        }
    }
}

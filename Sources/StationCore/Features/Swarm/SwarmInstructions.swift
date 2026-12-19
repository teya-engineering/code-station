import Foundation

// What each member of a swarm is told. The system prompt says how the board works and
// what the member's role is; it goes with every launch, so a member that is woken many
// turns later still knows. The coordinator's brief is the prompt its first turn runs with.
package enum SwarmInstructions {
    package static func systemPrompt(for member: Swarm.Member, in swarm: Swarm, scratch: String? = nil) -> String {
        let tools = "The board's tools come from the MCP server \"\(SwarmBoardServer.serverName)\"."
        // Said here because an agent with nowhere named picks a temporary folder of its
        // own, which nothing ever clears.
        let scratchRule = scratch.map { "\n" + """
        - Anything you make outside your worktree, such as a copy of the source, a log, a cache or build \
        output, goes in \($0). It is also your TMPDIR. The app deletes it when you leave the swarm, so never \
        put such files anywhere else, such as /tmp, where nothing would remove them. Read shared caches such as \
        ~/.m2 or ~/.gradle where they are rather than copying them, since a copy can run to many gigabytes.
        """ } ?? ""
        let common = """
        You are @\(member.name), the \(member.role.rawValue) of a swarm: a team of coding agents in Code Station \
        working one task together. Every member is a separate session, and the members talk only on one shared \
        board. \(tools)

        - Talk to other members only with board_post, addressing them as @name, a numbered group such as @fix, \
        or @all. Your chat replies are read by the person, never by another member.
        - board_read shows the posts addressed to you that you have not seen. board_read with all set to true \
        shows the whole board.
        - Everyone a post is addressed to is woken for a full turn to read it, so address only the members who \
        must act on it. Do not post to say you are ready, that you got a message, or how far a long command \
        has got. Post when you have a result, a problem or a question.
        - Keep posts short and concrete: what you did, the exact files and commands, and what you need.
        - The person approved commits on your own swarm branch when they started the swarm. Commit there \
        without asking. Never push, and never commit on any other branch.
        - When you have nothing left to do, end your turn. You use nothing while you wait, and the app wakes you \
        with the new posts the next time someone mentions you.
        - The board also has pinned notices. A notice wakes nobody, and every member sees all of them each time \
        it reads the board or is woken. Pin one with board_pin for anything the whole team should know while it \
        holds, such as a shared port or service you took, a file everyone depends on that you are changing, or \
        a problem outside the swarm that breaks everyone's build. Take it down with board_unpin as soon as it \
        stops being true.
        - Every member runs on the same machine, so heavy jobs slow each other down and can run it out of \
        memory. Before you start something heavy, such as a full test suite, a large build or a big container \
        run, call board_read and look at the notices. If another member has claimed a heavy job and is still \
        working, wait: do your lighter work first, or sleep a minute or two in the shell and read again. Then \
        claim it yourself with board_pin, saying what you are running, with until_turn_ends set to true, and \
        take the notice down with board_unpin the moment the job ends.\(scratchRule)
        """
        switch member.role {
        case .coordinator:
            return common + "\n\n" + """
            As the coordinator you do not do the technical work yourself. You split the task, add members with \
            swarm_add_member, judge what they report, merge their work with swarm_merge, and report to the person. \
            Every worker and verifier gets its own Git worktree of every project in this session, on a branch of its \
            own, so nothing they do reaches your checkout until you merge it. Every check is a full turn and often a \
            full build, so ask for each one once: workers run the checks closest to their change, the verifier runs \
            the wider ones, and you only check again when a merge brought several branches together. You can take \
            down any member's notice, so take down one that has gone stale and is holding the team up.

            When the team is done and its work is merged, write your report with swarm_report, then end your turn. \
            The report is what goes back to the person's own session, whose agent starts from it with none of this \
            board, so keep it short and concrete: what was done, what was decided and why, what was tried and \
            dropped, and what is left open, including the verifier's notes. A swarm that looked into something \
            rather than changing code puts what it found in findings. Calling swarm_report again replaces the report.
            """
        case .worker:
            return common + "\n\n" + """
            As a worker you work in your own Git worktree on your own branch. Stay inside what your brief says you \
            own. Run the checks closest to your change, such as the build and the tests for the code you touched, \
            not the whole suite unless your brief asks for it. Commit your work on your branch before you report \
            it, since only committed work can be merged. When you are done, post one short report to whoever your \
            brief says to report to, with the commit and the checks you ran.
            """
        case .verifier:
            return common + "\n\n" + """
            As a verifier you check other members' work; you do not write it. Your job is to catch what would make \
            the merge wrong, not to make the work perfect. When your brief arrives, end your turn without posting; \
            you are woken when a worker reports.

            - Read the worker's diff with git in its worktree (swarm_members lists where each one is) and run the \
            checks your brief names. Run nothing wider unless the diff gives you a concrete reason.
            - Only three things block: the diff breaks the build or a test, it does not do what the worker's brief \
            asked, or it breaks a rule in the repository's own instructions (such as CLAUDE.md or AGENTS.md). \
            Style, naming, small cleanups and anything you would only have done differently are notes, not problems.
            - Judge only what the diff changed. When a test fails, check once whether it also fails without the \
            diff. If it does, it is not the worker's problem: say so in a note and move on. Do not chase it.
            - Review the whole diff in one pass, then send every blocking problem in one post to the member who \
            wrote the code, with the file, the line and what is wrong, and set the post's kind to problem. After a \
            fix, check only what changed.
            - A worker gets at most \(Swarm.problemRounds) rounds of problems. If something still blocks after that, \
            post it to @\(Swarm.coordinatorName) alone as a problem and let it decide.
            - When nothing blocks, post your sign-off to @\(Swarm.coordinatorName) with the commands you ran, their \
            results and any notes, and set its kind to sign_off.
            """
        }
    }

    // The coordinator's first turn: the task, and how to run the swarm on it. The team
    // the person asked for is passed on as a wish: the coordinator still decides, since
    // only it has read the code.
    package static func coordinatorBrief(task: String, agents: [AgentKind], hints: Swarm.TeamHints? = nil) -> String {
        let installed = agents.map { "\($0.rawValue) (\($0.title))" }.joined(separator: ", ")
        let size = hints?.workers.map { " The person asked for \($0) workers, so split it that way unless the task plainly does not divide like that, and say so if it does not." } ?? ""
        let checks = "Name checks that fit the change, such as the build and the tests near it. Ask for the whole test "
            + "suite only when the change reaches across the code, since it can take longer than the work itself."
        let verifier: String
        let wake: String
        let agentsLine: String
        if let hints {
            if let checker = hints.verifierAgent {
                verifier = "Add one verifier on \(checker.rawValue), with the checks to run, and tell workers to report to it. \(checks)"
                wake = "When the verifier signs off, merge"
            } else {
                verifier = "The person asked for no verifier, so tell each worker to report to you and judge the reports yourself."
                wake = "When every worker has reported and its work holds up, merge"
            }
            agentsLine = "Agents you can put a member on: \(installed). The person asked for workers on \(hints.workerAgent.rawValue)"
                + (hints.verifierAgent.map { " and the verifier on \($0.rawValue)" } ?? "")
                + ". Keep to that unless an agent turns out not to be installed."
        } else {
            verifier = "Add a verifier for every two to four workers, with the checks to run, and tell workers to report to it. \(checks)"
            wake = "When the verifier signs off, merge"
            agentsLine = "Agents you can put a member on: \(installed). Use the same agent as yourself unless the person asked for "
                + "another one, and put the verifier on a different agent when more than one is installed and the person "
                + "asked for an independent check."
        }
        return """
        Run this task as a swarm, as its coordinator.

        Task: \(task)

        1. Read enough of the code to split the task into pieces that do not touch the same files, usually one \
        piece per file, package, repository or question.\(size)
        2. Add a worker for each piece with swarm_add_member. Give it a short lower-case name such as parser or \
        api-tests, or a numbered group such as fix-1, fix-2 for similar pieces. Its brief is posted on the board, \
        so make it say what the worker owns, what it must not touch, what done means, and who to report to. \
        If files are attached to the task, give each worker the full paths of the ones it needs; every member \
        can read them.
        3. \(verifier)
        4. End your turn once everyone is briefed. You will be woken when someone posts to you.
        5. \(wake) each worker with swarm_merge. Build once more in your own checkout only when you merged more \
        than one branch, since each branch was already checked on its own. Remove the members who are done with \
        swarm_remove_member. Then write your report with swarm_report, with any notes the verifier raised, and \
        end your turn.

        \(agentsLine)
        """
    }

    // What the session's agent is asked when the person starts a swarm partway through a
    // chat. The coordinator starts with nothing but this brief, so it has to carry what
    // the chat settled.
    package static let briefRequest = """
    The person is handing part of this work to a swarm: a coordinator and a team of agents that start with \
    none of this conversation. Write the brief the coordinator will start from. Cover:

    - The goal: what the swarm should do, and why.
    - What was agreed in this chat: decisions, the approach chosen, and what was ruled out.
    - Constraints: rules to follow, things that must not change, and anything you learned that the team \
    would otherwise find out the hard way.
    - The files, packages and areas involved, by path.
    - What is out of scope.
    - How to tell it is done: the checks to run and what they should show.

    Keep it short and concrete. Write only the brief, as plain text with no preamble and no closing remarks. \
    Do not start the work yourself, change any file or run anything that changes the project.
    """

    // What a member is sent when posts that mention it arrive while it waits.
    package static func wake(_ member: Swarm.Member, posts: [Swarm.Post], notices: String? = nil,
                             stopNote: String? = nil) -> String {
        (stopNote.map { $0 + "\n\n" } ?? "") + """
        New posts on the swarm board for @\(member.name):

        \(Swarm.transcript(of: posts))
        \(notices.map { "\n" + $0 + "\n" } ?? "")
        Act on them. Post anything another member needs with board_post, then end your turn. If nothing \
        here needs you to act, end your turn without posting.
        """
    }
}

// A call one of the agents made to the board, read back from the transcript so the call
// row can say what it did. Claude Code names an MCP tool "mcp__<server>__<tool>" and
// sends its input. Codex, Copilot and Kiro name it "MCP" with "<server>.<tool>" as the
// input. OpenCode names it "<server>_<tool>" and sends its input.
package struct SwarmToolCall: Equatable, Sendable {
    package enum Action: String, CaseIterable, Sendable {
        case post = "board_post"
        case read = "board_read"
        case members = "swarm_members"
        case add = "swarm_add_member"
        case remove = "swarm_remove_member"
        case merge = "swarm_merge"
        case pin = "board_pin"
        case unpin = "board_unpin"
        case report = "swarm_report"

        package var title: String {
            switch self {
            case .post: "Post"
            case .read: "Read"
            case .members: "Members"
            case .add: "Add member"
            case .remove: "Remove member"
            case .merge: "Merge"
            case .pin: "Pin"
            case .unpin: "Unpin"
            case .report: "Report"
            }
        }
    }

    package static let verb = "Board"

    package let action: Action
    // What the call's input said, when the agent sent it: who a post went to and its
    // first line, or the member a call names.
    package var subject: String?

    package init?(tool: ToolUse) {
        let server = SwarmBoardServer.serverName
        let name: String
        var input: [String: Any] = [:]
        if tool.name.hasPrefix("mcp__\(server)__") {
            name = String(tool.name.dropFirst("mcp__\(server)__".count))
            input = (try? JSONSerialization.jsonObject(with: Data(tool.input.utf8))) as? [String: Any] ?? [:]
        } else if tool.name.hasPrefix("\(server)_") {
            name = String(tool.name.dropFirst(server.count + 1))
            input = (try? JSONSerialization.jsonObject(with: Data(tool.input.utf8))) as? [String: Any] ?? [:]
        } else if tool.name == "MCP", tool.input.hasPrefix("\(server).") {
            name = String(tool.input.dropFirst(server.count + 1))
        } else {
            return nil
        }
        guard let action = Action(rawValue: name) else { return nil }
        self.action = action
        switch action {
        case .post:
            let to = (input["to"] as? [String] ?? []).map { "@" + $0.trimmingCharacters(in: CharacterSet(charactersIn: "@")) }
            let line = (input["text"] as? String)?.trimmed.split(separator: "\n").first.map(String.init)
            let parts = [to.isEmpty ? nil : to.joined(separator: ", "), line].compactMap { $0 }
            subject = parts.isEmpty ? nil : parts.joined(separator: " · ")
        case .add, .remove, .merge:
            subject = (input["name"] as? String).map { "@" + $0 }
        case .pin:
            subject = (input["text"] as? String)?.trimmed.split(separator: "\n").first.map(String.init)
        case .report:
            subject = (input["summary"] as? String)?.trimmed.split(separator: "\n").first.map(String.init)
        case .unpin:
            subject = (input["number"] as? Int).map { "#\($0)" } ?? (input["number"] as? String).map { "#" + $0 }
        case .read, .members:
            subject = nil
        }
    }

    package var argument: String {
        [action.title, subject].compactMap { $0 }.joined(separator: " · ")
    }
}

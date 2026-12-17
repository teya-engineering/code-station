import Foundation

// Which of the person's bots each member of a swarm wears. The coordinator keeps its
// session's bot. The rest of the team is dealt the person's other bots in order, so the
// members can be told apart by face, and the deal starts again when there are more
// members than bots.
package enum SwarmBots {
    // The bot for the member that joins after `index` others. Nil leaves the choice to
    // the session, which then wears the built-in bot.
    package static func deal(to index: Int, coordinator: String?, bots: [String]) -> String? {
        let others = bots.filter { $0 != coordinator }
        guard !others.isEmpty else { return coordinator }
        return others[index % others.count]
    }
}

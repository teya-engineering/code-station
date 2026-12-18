import Foundation

// What one finished turn cost. Read off the CLI's result event, which reports the whole
// turn including every tool call inside it.
package struct TurnUsage: Equatable, Sendable {
    package var costUSD: Double = 0
    // Plan credits, for an agent that counts in credits rather than dollars (Kiro).
    package var credits: Double = 0
    package var inputTokens = 0
    package var outputTokens = 0
    package var cacheReadTokens = 0
    package var cacheWriteTokens = 0
    // What the model is told to use for this model, when it says.
    package var contextWindow = 0
    package var model: String?
    // The running cost total the agent last reported for its whole conversation, for an
    // agent that counts from the conversation's first turn rather than this process's
    // (OpenCode). A later process subtracts it, so nothing is counted twice.
    package var reportedCostTotal: Double?
}

import Foundation

// Something an agent's CLI or server could not do, in words fit to show as they are.
package struct AgentFailure: LocalizedError, Sendable {
    package let message: String

    package init(message: String) {
        self.message = message
    }
    package var errorDescription: String? { message }
}

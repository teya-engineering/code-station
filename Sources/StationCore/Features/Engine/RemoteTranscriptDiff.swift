import Foundation

package struct RemoteMessageDigest: Equatable {
    package let role: String
    package let date: Date
    package let textCount: Int
    package let textHash: Int
    package let structure: Int
    package let attachments: Int
    package let toolOrder: [String]
    package let tools: [String: Int]

    package init(role: String, date: Date, textCount: Int, textHash: Int, structure: Int, attachments: Int, toolOrder: [String], tools: [String: Int]) {
        self.role = role
        self.date = date
        self.textCount = textCount
        self.textHash = textHash
        self.structure = structure
        self.attachments = attachments
        self.toolOrder = toolOrder
        self.tools = tools
    }
}

package enum RemoteTranscriptDiff {
    package static func digest(of message: RemoteMessage) -> RemoteMessageDigest {
        RemoteMessageDigest(
            role: message.role,
            date: message.date,
            textCount: message.text.count,
            textHash: message.text.hashValue,
            structure: message.structureDigest,
            attachments: message.attachments.hashValue,
            toolOrder: message.tools.map(\.id),
            tools: Dictionary(message.tools.map { ($0.id, $0.digest) },
                              uniquingKeysWith: { first, _ in first }))
    }

    // A live answer grows one chunk at a time, so the usual change is a longer text with
    // everything else untouched. Anything that rewrites what the client already drew falls
    // back to the whole message, since patching it would need the old text to undo.
    package static func change(from previous: RemoteMessageDigest, to current: RemoteMessageDigest,
                       message: RemoteMessage) -> RemoteChange {
        guard previous.role == current.role,
              previous.date == current.date,
              previous.structure == current.structure,
              previous.attachments == current.attachments,
              previous.toolOrder == current.toolOrder,
              current.textCount >= previous.textCount else { return .full(message) }

        var appended: String?
        if previous.textHash != current.textHash {
            let kept = String(message.text.prefix(previous.textCount))
            guard kept.hashValue == previous.textHash else { return .full(message) }
            appended = String(message.text.dropFirst(previous.textCount))
        }

        let tools = message.tools.filter { previous.tools[$0.id] != current.tools[$0.id] }
        return .patch(id: message.id, textAppend: appended, tools: tools.isEmpty ? nil : tools)
    }
}

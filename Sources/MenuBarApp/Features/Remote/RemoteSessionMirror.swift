import Foundation
import StationCore

// One conversation on another machine, as this Mac last heard it: all of it from a snapshot,
// then moved along by updates. It follows the same rules as the phone, so both clients
// read the feed the same way. When an update does not fit what is here, the two sides
// have drifted, and only the host can say what is true, so the caller asks it again.
struct RemoteSessionMirror {
    let sessionID: String
    private(set) var header: RemoteHeader
    private(set) var order: [String]
    private(set) var queued: [RemoteQueuedPrompt]
    private(set) var permission: RemotePermission?
    private var byID: [String: RemoteMessage]

    init(_ snapshot: RemoteSnapshot) {
        sessionID = snapshot.sessionID
        header = snapshot.header
        order = snapshot.messages.map(\.id)
        queued = snapshot.queued
        permission = snapshot.permission
        byID = Dictionary(snapshot.messages.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    }

    var messages: [RemoteMessage] { order.compactMap { byID[$0] } }

    func message(_ id: String) -> RemoteMessage? { byID[id] }

    // False when the update does not fit, in which case nothing here has changed.
    mutating func apply(_ update: RemoteUpdate) -> Bool {
        var next = self
        if let header = update.header { next.header = header }
        if let queued = update.queued { next.queued = queued }
        if let order = update.order { next.order = order }
        if update.permissionCleared == true { next.permission = nil }
        if let permission = update.permission { next.permission = permission }

        for change in update.changed ?? [] {
            if change.kind == "full" {
                guard let role = change.role, let date = change.date else { return false }
                next.byID[change.id] = RemoteMessage(id: change.id, role: role, text: change.text ?? "",
                                                     date: date, attachments: change.attachments ?? [],
                                                     blocks: change.blocks ?? [])
                continue
            }
            guard var message = next.byID[change.id] else { return false }
            if let appended = change.textAppend {
                guard let prose = message.blocks.lastIndex(where: { $0.kind == "prose" }) else { return false }
                message.text += appended
                message.blocks[prose].text = (message.blocks[prose].text ?? "") + appended
            }
            for tool in change.tools ?? [] {
                guard let block = message.blocks.firstIndex(where: { $0.tools?.contains { $0.id == tool.id } == true }),
                      let at = message.blocks[block].tools?.firstIndex(where: { $0.id == tool.id }) else {
                    return false
                }
                message.blocks[block].tools?[at] = tool
            }
            next.byID[change.id] = message
        }

        // The host only sends the last stretch of a long conversation, so a message that
        // falls out of the order is let go rather than kept for good.
        if update.order != nil {
            let kept = Set(next.order)
            next.byID = next.byID.filter { kept.contains($0.key) }
        }
        self = next
        return true
    }
}

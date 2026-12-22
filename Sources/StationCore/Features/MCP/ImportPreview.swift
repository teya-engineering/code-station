import Foundation

// The servers a paste holds, read the same way the import reads it, so the Add sheet can
// list them as the person types: the name, how it is reached, and whether the name is one
// the agents refuse or one that would replace a server already here.
package struct ImportPreview: Equatable, Sendable {
    package struct Found: Equatable, Sendable, Identifiable {
        package enum Note: Equatable, Sendable {
            case none
            case badName
            case replaces
        }

        package let name: String
        package let remote: Bool
        // The command line or the URL.
        package let reach: String
        package let note: Note

        package var id: String { name }
    }

    package let found: [Found]

    package var addable: [Found] { found.filter { $0.note != .badName } }

    // Nil when the text does not read as JSON or holds no servers, since the sheet already
    // says why in those cases.
    package static func read(_ text: String, existing: [String]) -> ImportPreview? {
        guard let root = JSONPayload.read(text).value as? [String: Any] else { return nil }
        let (wrapper, map) = JSONPayload.servers(in: root)
        // A bare server with no name is refused by the import, and the sheet says why.
        if wrapper.isEmpty, JSONPayload.isServer(root) { return nil }
        let found: [Found] = map.keys.sorted().compactMap { name in
            guard let entry = map[name] as? [String: Any] else { return nil }
            let url = entry["url"] as? String
            let command = entry["command"] as? String
            guard url != nil || command != nil else { return nil }
            let args = (entry["args"] as? [Any])?.map { "\($0)" } ?? []
            let note: Found.Note = !ServerName.isValid(name) ? .badName
                : existing.contains(name) ? .replaces : .none
            return Found(name: name,
                         remote: command == nil,
                         reach: command.map { ([$0] + args).joined(separator: " ") } ?? url ?? "",
                         note: note)
        }
        return found.isEmpty ? nil : ImportPreview(found: found)
    }
}

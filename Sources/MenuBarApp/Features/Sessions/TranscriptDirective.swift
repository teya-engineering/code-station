import Foundation
import StationCore

enum TranscriptDirective {
    enum Result: Equatable {
        case attributes([String: String])
        case incomplete
        case invalid
    }

    static func read(_ line: String, named name: String) -> Result {
        let prefix = "::\(name){"
        if line.hasPrefix("::\(name.split(separator: "-")[0])-"), prefix.hasPrefix(line) {
            return .incomplete
        }
        guard line.hasPrefix(prefix) else { return .invalid }
        var rest = line.dropFirst(prefix.count)
        var attributes: [String: String] = [:]
        while true {
            rest = rest.drop(while: { $0 == " " || $0 == "\t" })
            guard let first = rest.first else { return .incomplete }
            if first == "}" {
                return rest.count == 1 ? .attributes(attributes) : .invalid
            }
            let key = rest.prefix { $0.isASCII && ($0.isLetter || $0 == "_") }
            guard !key.isEmpty else { return .invalid }
            rest = rest.dropFirst(key.count).drop(while: { $0 == " " || $0 == "\t" })
            guard let equals = rest.first else { return .incomplete }
            guard equals == "=" else { return .invalid }
            rest = rest.dropFirst().drop(while: { $0 == " " || $0 == "\t" })
            guard let quote = rest.first else { return .incomplete }
            guard quote == "\"" else { return .invalid }
            var quoted = "\""
            var escaped = false
            var closed = false
            rest = rest.dropFirst()
            while let character = rest.first {
                rest = rest.dropFirst()
                quoted.append(character)
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    closed = true
                    break
                }
            }
            guard closed else { return .incomplete }
            guard let value = try? JSONDecoder().decode(String.self, from: Data(quoted.utf8)),
                  attributes[String(key)] == nil else { return .invalid }
            attributes[String(key)] = value
            if let next = rest.first, next != "}", next != " ", next != "\t" { return .invalid }
        }
    }
}

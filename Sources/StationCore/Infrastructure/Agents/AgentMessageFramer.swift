import Foundation

package struct AgentMessageFramer {
    package enum Format { case jsonLines, contentLength }
    package enum Failure: Error { case invalidLength }

    package let format: Format
    private var lines = LineFramer()
    private var buffer = Data()

    package init(format: Format) { self.format = format }

    // One message as the bytes the server reads: the body, with a new line after it or a
    // byte count ahead of it. Nil when the message cannot be written as JSON.
    package func frame(_ message: [String: Any]) -> Data? {
        guard let body = try? JSONSerialization.data(withJSONObject: message) else { return nil }
        return switch format {
        case .jsonLines: body + Data([0x0A])
        case .contentLength: Data("Content-Length: \(body.count)\r\n\r\n".utf8) + body
        }
    }

    package mutating func append(_ data: Data) {
        switch format {
        case .jsonLines: lines.append(data)
        case .contentLength: buffer.append(data)
        }
    }

    package mutating func next() throws -> Data? {
        if format == .jsonLines { return lines.next() }
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let header = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
        guard let line = header.components(separatedBy: "\r\n").first(where: {
            $0.lowercased().hasPrefix("content-length:")
        }), let length = Int(String(line.dropFirst("Content-Length:".count)).trimmed),
              (0...32 * 1024 * 1024).contains(length) else {
            buffer.removeAll()
            throw Failure.invalidLength
        }
        guard buffer.distance(from: end.upperBound, to: buffer.endIndex) >= length else { return nil }
        let bodyEnd = buffer.index(end.upperBound, offsetBy: length)
        let body = Data(buffer[end.upperBound..<bodyEnd])
        buffer.removeSubrange(..<bodyEnd)
        return body
    }
}

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

package enum HTTPMethod: String, CaseIterable, Identifiable, Codable {
    case get = "GET", post = "POST", put = "PUT", patch = "PATCH", delete = "DELETE", head = "HEAD"

    package var id: String { rawValue }

    // URLSession refuses a GET or HEAD that carries a body, failing with the misleading
    // "resource exceeds maximum size".
    package var canCarryBody: Bool { self != .get && self != .head }
}

package struct SavedRequest: Identifiable, Codable, Equatable {
    package var id = UUID()
    package var name: String
    package var isPinned = false
    // This stays optional so collections saved before folders existed still decode.
    // The store assigns missing and unknown folders to Default as it loads them.
    package var folderID: UUID?
    package var method: HTTPMethod = .get
    package var url: String = ""
    package var headers: [HeaderField] = []
    // Query params are appended to the URL as ?key=value; path params fill the :name
    // segments typed into the URL. A path param belongs to its :name, so it is found by
    // key and there is one value for each name.
    package var queryParams: [HeaderField] = []
    package var pathParams: [HeaderField] = []
    package var bodyType: BodyType = .none
    package var body: String = ""
    // What is attached as the Authorization header when the request is sent.
    package var authMode: AuthMode = .environmentToken
    // The password that goes with it is held in the Keychain under this request's id, so
    // the collection file never carries one.
    package var basicUsername: String = ""

    // Before the mode was a choice, a request either sent the environment's token or
    // nothing at all.
    private enum LegacyKeys: String, CodingKey { case useAuth }

    // Written by hand so a file saved before a field existed still loads, with the new
    // field taking its default instead of the whole collection being thrown away.
    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "Untitled"
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        folderID = try container.decodeIfPresent(UUID.self, forKey: .folderID)
        method = try container.decodeIfPresent(HTTPMethod.self, forKey: .method) ?? .get
        url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
        headers = try container.decodeIfPresent([HeaderField].self, forKey: .headers) ?? []
        queryParams = try container.decodeIfPresent([HeaderField].self, forKey: .queryParams) ?? []
        pathParams = try container.decodeIfPresent([HeaderField].self, forKey: .pathParams) ?? []
        bodyType = try container.decodeIfPresent(BodyType.self, forKey: .bodyType) ?? .none
        body = try container.decodeIfPresent(String.self, forKey: .body) ?? ""
        authMode = try container.decodeIfPresent(AuthMode.self, forKey: .authMode)
            ?? Self.legacyAuthMode(from: decoder)
        basicUsername = try container.decodeIfPresent(String.self, forKey: .basicUsername) ?? ""
    }

    private static func legacyAuthMode(from decoder: Decoder) -> AuthMode {
        guard let legacy = try? decoder.container(keyedBy: LegacyKeys.self),
              let useAuth = try? legacy.decode(Bool.self, forKey: .useAuth) else {
            return .environmentToken
        }
        return useAuth ? .environmentToken : .none
    }

    package init(id: UUID = UUID(), name: String, folderID: UUID? = nil,
         method: HTTPMethod = .get, url: String = "",
         headers: [HeaderField] = [], queryParams: [HeaderField] = [],
         pathParams: [HeaderField] = [], bodyType: BodyType = .none, body: String = "",
         authMode: AuthMode = .environmentToken, basicUsername: String = "") {
        self.id = id
        self.name = name
        self.folderID = folderID
        self.method = method
        self.url = url
        self.headers = headers
        self.queryParams = queryParams
        self.pathParams = pathParams
        self.bodyType = bodyType
        self.body = body
        self.authMode = authMode
        self.basicUsername = basicUsername
    }

    // The URL with the params folded in. {{env}} is left alone, so the result is still
    // a template for the environment to resolve on send.
    package var expandedURL: String {
        let range = Self.pathRange(of: url)
        let path = url[range].split(separator: "/", omittingEmptySubsequences: false).map { segment in
            guard segment.first == ":",
                  let param = pathParams.first(where: {
                      $0.enabled && !$0.key.isEmpty && !$0.value.isEmpty && $0.key == segment.dropFirst()
                  }) else { return String(segment) }
            return param.value
        }.joined(separator: "/")
        let expanded = String(url[..<range.lowerBound]) + path + url[range.upperBound...]
        let query = queryParams
            .filter { $0.enabled && !$0.key.isEmpty }
            .map { "\(Self.queryEncoded($0.key))=\(Self.queryEncoded($0.value))" }
            .joined(separator: "&")
        guard !query.isEmpty else { return expanded }
        let fragmentStart = expanded.firstIndex(of: "#") ?? expanded.endIndex
        let address = expanded[..<fragmentStart]
        let fragment = expanded[fragmentStart...]
        let separator = address.contains("?")
            ? (address.hasSuffix("?") || address.hasSuffix("&") ? "" : "&")
            : "?"
        return address + separator + query + fragment
    }

    // The :names in the address, each once, in the order they are written.
    package var pathNames: [String] {
        var seen = Set<String>()
        return url[Self.pathRange(of: url)].split(separator: "/").compactMap { segment in
            guard segment.first == ":", segment.count > 1 else { return nil }
            let name = String(segment.dropFirst())
            return seen.insert(name).inserted ? name : nil
        }
    }

    package var pathParameterNames: Set<String> { Set(pathNames) }

    // A value that is switched off counts as not set, since nothing fills its :name.
    package func pathValue(for name: String) -> String {
        pathParams.first { $0.enabled && $0.key == name }?.value ?? ""
    }

    package mutating func setPathValue(_ value: String, for name: String) {
        if let index = pathParams.firstIndex(where: { $0.key == name }) {
            pathParams[index].value = value
            pathParams[index].enabled = true
        } else {
            pathParams.append(HeaderField(key: name, value: value))
        }
    }

    // Keep the authority, query and fragment out of path substitution. Slicing the
    // original text also preserves unresolved {{properties}} and existing escapes.
    package static func pathRange(of url: String) -> Range<String.Index> {
        let end = url.firstIndex(where: { $0 == "?" || $0 == "#" }) ?? url.endIndex
        let address = url[..<end]
        let authorityEnd = address.range(of: "://")?.upperBound
            ?? (address.hasPrefix("//") ? address.index(address.startIndex, offsetBy: 2) : nil)
        let start = authorityEnd.map { address[$0...].firstIndex(of: "/") ?? end } ?? url.startIndex
        return start..<end
    }

    // A space or & in a value must not change the URL's shape. Braces stay as typed so
    // {{env}} still resolves inside a param.
    private static let queryAllowed: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "&=+#")
        set.insert(charactersIn: "{}")
        return set
    }()

    private static func queryEncoded(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: queryAllowed) ?? text
    }

    // The body as it goes on the wire. Only a form body is changed on the way out.
    package var sentBody: String {
        bodyType == .form ? Self.formEncoded(body) : body
    }

    // The Form editor holds one key=value pair per line, since that is how a form reads,
    // but on the wire the pairs are joined with &. An & inside a line still splits it,
    // so a body typed on one line, the way it is sent, keeps working.
    package static func formEncoded(_ text: String) -> String {
        text.split(whereSeparator: { $0.isNewline || $0 == "&" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { pair in
                guard let equals = pair.firstIndex(of: "=") else { return formEncodedPart(pair) }
                return formEncodedPart(String(pair[..<equals])) + "="
                    + formEncodedPart(String(pair[pair.index(after: equals)...]))
            }
            .joined(separator: "&")
    }

    // Everything outside the plain letters and marks is escaped, so a + or / in a client
    // secret reaches the server as itself rather than as a space or a broken pair. A %
    // that already starts an escape is kept, so a value copied from an encoded body is
    // not encoded twice.
    private static func formEncodedPart(_ text: String) -> String {
        let bytes = Array(text.utf8)
        var encoded = ""
        for (index, byte) in bytes.enumerated() {
            let startsEscape = byte == UInt8(ascii: "%") && index + 2 < bytes.count
                && isHexDigit(bytes[index + 1]) && isHexDigit(bytes[index + 2])
            if startsEscape || formUnreserved.contains(byte) {
                encoded.append(Character(Unicode.Scalar(byte)))
            } else {
                encoded += String(format: "%%%02X", byte)
            }
        }
        return encoded
    }

    private static let formUnreserved = Set(
        "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~".utf8)

    private static func isHexDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
            || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte)
            || (UInt8(ascii: "A")...UInt8(ascii: "F")).contains(byte)
    }
}

// Raw values must escape literal percent signs as well as form separators.
package enum FormURLEncoding {
    package static func component(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}

// What the body is sent as. The choice picks the Content-Type header, so a request with
// no body of its own does not need one at all.
package enum BodyType: String, CaseIterable, Identifiable, Codable {
    case none, json, text, form

    package var id: String { rawValue }

    package var label: String {
        switch self {
        case .none: "None"
        case .json: "JSON"
        case .text: "Text"
        case .form: "Form"
        }
    }

    package var contentType: String? {
        switch self {
        case .none: nil
        case .json: "application/json"
        case .text: "text/plain"
        case .form: "application/x-www-form-urlencoded"
        }
    }
}

// How a request fills in its Authorization header. Most services here take the
// environment's token, but some only ever had a username and password, so the request
// picks which one it sends.
package enum AuthMode: String, CaseIterable, Identifiable, Codable {
    case none, environmentToken, basic

    package var id: String { rawValue }

    package var label: String {
        switch self {
        case .none: "None"
        case .environmentToken: "Environment token"
        case .basic: "Basic"
        }
    }
}

package struct HeaderField: Identifiable, Codable, Equatable {
    package var id = UUID()
    package var key: String
    package var value: String
    // Headers are switched off rather than deleted so a token can be parked between runs.
    package var enabled = true

    package init(id: UUID = UUID(), key: String, value: String, enabled: Bool = true) {
        self.id = id
        self.key = key
        self.value = value
        self.enabled = enabled
    }

    // A header is written and copied as one "Name: value" line, so pasting the whole
    // line into the name box is the natural move. The colon splits it instead of
    // becoming part of the name. Whatever follows takes over the value, since a pasted
    // line is the whole header; a name ending in a bare colon leaves the value alone,
    // which is what typing the colon by hand should do.
    package mutating func splitPastedName() {
        guard let colon = key.firstIndex(of: ":") else { return }
        let rest = key[key.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        key = key[..<colon].trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { value = rest }
    }

    // A field name is a token: letters, digits and a few marks, nothing else. Foundation
    // does not check, so a name with a space or a colon in it goes on the wire as typed.
    // An HTTP/1.1 server treats that as a header nobody reads, but an HTTP/2 server
    // cannot encode it at all and drops the stream, which surfaces as a lost connection
    // rather than as anything naming the header. Catching it here is the only place the
    // real reason is still known.
    package static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && name.allSatisfy(nameCharacters.contains)
    }

    private static let nameCharacters = Set(
        "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!#$%&'*+-.^_`|~")
}

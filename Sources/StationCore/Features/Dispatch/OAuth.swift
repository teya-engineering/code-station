#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The two grants worth having here: the browser dance for calling an API as yourself,
// and the straight token call for service-to-service credentials.
package enum GrantType: String, CaseIterable, Identifiable, Codable {
    case authorizationCodePKCE, clientCredentials

    package var id: String { rawValue }

    package var label: String {
        switch self {
        case .authorizationCodePKCE: "Authorization Code (PKCE)"
        case .clientCredentials: "Client Credentials"
        }
    }

    package var usesBrowser: Bool { self == .authorizationCodePKCE }
}

// Where the client id and secret go on the token call. Providers differ, and sending
// them the wrong way is a plain 401 with no hint, so it is a setting rather than a guess.
package enum ClientAuthentication: String, CaseIterable, Identifiable, Codable {
    case body, basicHeader

    package var id: String { rawValue }

    package var label: String {
        switch self {
        case .body: "Send client credentials in body"
        case .basicHeader: "Send as Basic Auth header"
        }
    }
}

// What a token is good for. A token belongs to the client and the provider that issued it,
// so the settings that produced it are kept beside it and checked before it is sent.
package struct TokenIdentity: Codable, Equatable {
    package var grant: GrantType
    package var authURL: String
    package var tokenURL: String
    package var clientID: String
    package var scope: String
}

// One environment's whole OAuth setup. The secret lives in the Keychain; the store's
// file only ever holds the addresses and the client id.
package struct OAuthConfig: Codable, Equatable {
    package var grant: GrantType = .authorizationCodePKCE
    package var authURL = ""
    package var tokenURL = ""
    package var clientID = ""
    package var clientSecret = ""
    package var scope = ""
    package var state = ""
    // The redirect the identity provider sends the browser back to. It has to be one the
    // provider already allows for this client, which is why it is editable.
    package var callbackURL = "http://localhost:8234/callback"
    package var headerPrefix = "Bearer"
    package var clientAuth: ClientAuthentication = .body

    package init(grant: GrantType = .authorizationCodePKCE, authURL: String = "", tokenURL: String = "", clientID: String = "", clientSecret: String = "", scope: String = "", state: String = "", callbackURL: String = "http://localhost:8234/callback", headerPrefix: String = "Bearer", clientAuth: ClientAuthentication = .body) {
        self.grant = grant
        self.authURL = authURL
        self.tokenURL = tokenURL
        self.clientID = clientID
        self.clientSecret = clientSecret
        self.scope = scope
        self.state = state
        self.callbackURL = callbackURL
        self.headerPrefix = headerPrefix
        self.clientAuth = clientAuth
    }

    // The parts of the setup a token is tied to. The rest - the callback, the header
    // prefix, where the secret goes - only shapes how the token is fetched.
    package var identity: TokenIdentity {
        TokenIdentity(grant: grant, authURL: authURL.trimmed, tokenURL: tokenURL.trimmed,
                      clientID: clientID.trimmed, scope: scope.trimmed)
    }

    // Pasted values arrive with stray whitespace, and an identity provider answers a
    // client id with a trailing space as an unknown client. Every field is trimmed
    // before it goes anywhere near a request.
    package func cleaned() -> OAuthConfig {
        var config = self
        config.authURL = authURL.trimmed
        config.tokenURL = tokenURL.trimmed
        config.clientID = clientID.trimmed
        config.clientSecret = clientSecret.trimmed
        config.scope = scope.trimmed
        config.state = state.trimmed
        config.callbackURL = callbackURL.trimmed
        config.headerPrefix = headerPrefix.trimmed
        return config
    }

    package var callbackPort: UInt16? {
        guard let port = URLComponents(string: callbackURL)?.port else { return nil }
        return UInt16(exactly: port)
    }

    // A callback on this machine can be caught by listening for it. Anything else, such as
    // a provider that only allows a callback owned by another client, ends up on a page
    // so the code has to be carried back by hand.
    package var usesLoopback: Bool {
        guard let host = URLComponents(string: callbackURL)?.host else { return false }
        return ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host)
    }

    // Everything the chosen grant cannot run without.
    package var missing: [String] {
        var gaps: [String] = []
        if tokenURL.trimmed.isEmpty { gaps.append("Access token URL") }
        if clientID.trimmed.isEmpty { gaps.append("Client ID") }
        if grant.usesBrowser {
            if authURL.trimmed.isEmpty { gaps.append("Auth URL") }
            if callbackURL.trimmed.isEmpty { gaps.append("Callback URL") }
            if usesLoopback, callbackPort == nil { gaps.append("a port on the callback URL") }
        }
        return gaps
    }

    // The token endpoint without its scheme, short enough for the token card's one line.
    package var tokenHost: String {
        tokenURL
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
    }
}

// What the browser ended up on, pasted back by hand. Providers put the code in the query
// of the redirect, so either the whole URL or the code on its own is enough to go on.
package enum RedirectAnswer {
    case code(String, state: String?)
    case refused(String)
    case unreadable

    package static func parse(_ text: String) -> RedirectAnswer {
        let trimmed = text.trimmed
        guard !trimmed.isEmpty else { return .unreadable }

        if let items = URLComponents(string: trimmed)?.queryItems, !items.isEmpty {
            func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
            if let error = value("error") {
                return .refused([error, value("error_description")].compactMap { $0 }.joined(separator: ": "))
            }
            if let code = value("code") { return .code(code, state: value("state")) }
            return .unreadable
        }

        // A code copied on its own, without the URL around it.
        guard !trimmed.contains(where: \.isWhitespace), !trimmed.contains("://") else { return .unreadable }
        return .code(trimmed, state: nil)
    }
}

package struct OAuthToken: Codable, Equatable {
    package var accessToken: String
    package var refreshToken: String?
    package var tokenType: String
    package var scope: String?
    package var expiresAt: Date?
    package var obtainedAt: Date
    // Missing on a token stored before this was recorded. That says nothing about where the
    // token came from, so such a token is taken at face value rather than thrown away.
    package var identity: TokenIdentity?

    package init(accessToken: String, refreshToken: String? = nil, tokenType: String, scope: String? = nil, expiresAt: Date? = nil, obtainedAt: Date, identity: TokenIdentity? = nil) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.tokenType = tokenType
        self.scope = scope
        self.expiresAt = expiresAt
        self.obtainedAt = obtainedAt
        self.identity = identity
    }

    package func matches(_ config: OAuthConfig) -> Bool {
        identity == nil || identity == config.identity
    }

    package var isExpired: Bool {
        guard let expiresAt else { return false }
        // A token that dies in the next few seconds is already useless to a request that
        // still has to travel.
        return expiresAt.timeIntervalSinceNow < 10
    }

    // The short remaining life on the token card: "41 min".
    package var remainingText: String {
        guard let expiresAt else { return "no expiry" }
        let seconds = Int(expiresAt.timeIntervalSinceNow)
        if seconds <= 0 { return "expired" }
        if seconds < 60 { return "\(seconds) s" }
        if seconds < 3600 { return "\(seconds / 60) min" }
        return "\(seconds / 3600) h \((seconds % 3600) / 60) min"
    }

    // The full sentence in the Environments sheet: "Token valid for 41 min".
    package var validityText: String {
        guard expiresAt != nil else { return "Token has no expiry" }
        return isExpired ? "Token expired" : "Token valid for \(remainingText)"
    }
}

// The provider's answer on the token endpoint, in both its shapes.
package struct TokenResponse: Decodable {
    package var accessToken: String?
    package var refreshToken: String?
    package var tokenType: String?
    package var expiresIn: Double?
    package var scope: String?
    package var error: String?
    package var errorDescription: String?

    package func token(keepingRefresh existing: String?, identity: TokenIdentity?) -> OAuthToken? {
        guard let accessToken else { return nil }
        return OAuthToken(accessToken: accessToken,
                          refreshToken: refreshToken ?? existing,
                          tokenType: tokenType ?? "Bearer",
                          scope: scope,
                          expiresAt: expiresIn.map { Date().addingTimeInterval($0) },
                          obtainedAt: Date(),
                          identity: identity)
    }

    package var failure: String? {
        guard let error else { return nil }
        return [error, errorDescription].compactMap { $0 }.joined(separator: ": ")
    }
}

package struct OAuthError: LocalizedError {
    package let message: String
    package init(_ message: String) { self.message = message }
    package var errorDescription: String? { message }
}

// PKCE: a secret made up per attempt, sent to the browser only as a hash, and proved on
// the token call. It is what makes a public client safe without a secret to leak.
package enum PKCE {
    package static func verifier() -> String {
        let allowed = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<64).map { _ in allowed.randomElement()! })
    }

    package static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
    }
}

extension OAuthConfig {
    package func tokenRequest(fields: [String: String]) throws -> URLRequest {
        guard let url = URL(string: tokenURL) else {
            throw OAuthError("The access token URL is not valid.")
        }

        var fields = fields
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        switch clientAuth {
        case .body:
            fields["client_id"] = clientID
            if !clientSecret.isEmpty { fields["client_secret"] = clientSecret }
        case .basicHeader:
            let pair = "\(FormURLEncoding.component(clientID)):\(FormURLEncoding.component(clientSecret))"
            request.setValue("Basic \(Data(pair.utf8).base64EncodedString())",
                             forHTTPHeaderField: "Authorization")
            // Providers that read the header still expect the id in the body for PKCE.
            if fields["grant_type"] == "authorization_code" { fields["client_id"] = clientID }
        }

        request.httpBody = Data(fields.sorted { $0.key < $1.key }.map {
            "\(FormURLEncoding.component($0.key))=\(FormURLEncoding.component($0.value))"
        }.joined(separator: "&").utf8)
        return request
    }
}

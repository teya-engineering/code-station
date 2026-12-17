import Foundation
import Security

// The secret a client proves itself with before it may do anything else.
package enum EngineToken {
    // A client that has not proved itself has one short thing to say. This leaves room for
    // the version and the secret many times over, and keeps a stranger from making the app
    // decode megabytes on the main actor.
    package static let unprovenMessageLimit = 4096

    package static func make() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes {
            SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!)
        }
        guard status == errSecSuccess else {
            throw LANServerFailure(message: "A secure code could not be created.")
        }
        return Data(bytes).base64URLEncoded
    }

    // Takes the same time however much of the secret matches, so the answer's timing says
    // nothing about how close a guess came.
    package static func matches(_ given: String, _ expected: String) -> Bool {
        let left = [UInt8](given.utf8)
        let right = [UInt8](expected.utf8)
        guard left.count == right.count else { return false }
        return zip(left, right).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

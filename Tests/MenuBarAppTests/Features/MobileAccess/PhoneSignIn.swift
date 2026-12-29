import Foundation
import Testing
@testable import StationCore

// Signs in to the phone server the way the phone page does: the secret from the code is
// traded once for a cookie, and the socket carries that cookie.
enum PhoneSignIn {
    // What the page does with the secret from the code, read the way a browser keeps the
    // cookie the answer sets.
    static func pair(port: Int, id: String, secret: String) async throws -> (status: Int, token: String?) {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/m/\(id)/pair")!)
        request.httpMethod = "POST"
        request.httpBody = Data(secret.utf8)
        request.httpShouldHandleCookies = false
        let response = try #require(try await URLSession(configuration: .ephemeral).data(for: request).1 as? HTTPURLResponse)
        let token = response.value(forHTTPHeaderField: "Set-Cookie")
            .flatMap { $0.split(separator: ";").first }
            .map { String($0.dropFirst(LANWebSocketServer.deviceCookie.count + 1)) }
        return (response.statusCode, token)
    }

    static func socket(port: Int, id: String, token: String?) -> URLSessionWebSocketTask {
        var request = URLRequest(url: URL(string: "ws://127.0.0.1:\(port)/socket/\(id)")!)
        if let token { request.setValue("\(LANWebSocketServer.deviceCookie)=\(token)", forHTTPHeaderField: "Cookie") }
        let socket = URLSession(configuration: .ephemeral).webSocketTask(with: request)
        socket.resume()
        return socket
    }
}

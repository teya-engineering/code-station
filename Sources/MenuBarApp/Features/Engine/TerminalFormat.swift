import Foundation

// What a client is sent from a shell it opened in a session's folder. The bytes are the
// shell's raw output, escape codes and all, as base64, since the message is JSON. The
// client's own terminal draws them.

struct RemoteTerminalOutput: Codable, Equatable {
    var type = "terminalOutput"
    let sessionID: String
    let data: String
}

struct RemoteTerminalExit: Codable, Equatable {
    var type = "terminalExit"
    let sessionID: String
    let status: Int32
}

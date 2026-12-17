import Foundation

// What a client is sent from a shell it opened in a session's folder. The bytes are the
// shell's raw output, escape codes and all, as base64, since the message is JSON. The
// client's own terminal draws them.

package struct RemoteTerminalOutput: Codable, Equatable {
    package var type = "terminalOutput"
    package let sessionID: String
    package let data: String

    package init(type: String = "terminalOutput", sessionID: String, data: String) {
        self.type = type
        self.sessionID = sessionID
        self.data = data
    }
}

package struct RemoteTerminalExit: Codable, Equatable {
    package var type = "terminalExit"
    package let sessionID: String
    package let status: Int32

    package init(type: String = "terminalExit", sessionID: String, status: Int32) {
        self.type = type
        self.sessionID = sessionID
        self.status = status
    }
}

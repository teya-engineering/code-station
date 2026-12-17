#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation

// The shell a terminal runs, the same in the drawer on this Mac and in a shell a remote
// client opens.
package enum TerminalShell {
    package static let path: String = {
        // The login shell is what the user actually configured. A service started by
        // systemd has no SHELL, so the account's own entry is asked next, and only then
        // the platform's default.
        let account = getpwuid(getuid()).flatMap { $0.pointee.pw_shell.map { String(cString: $0) } }
        #if os(Linux)
        let fallback = "/bin/bash"
        #else
        let fallback = "/bin/zsh"
        #endif
        let candidates = [ProcessInfo.processInfo.environment["SHELL"], account, fallback, "/bin/sh"]
        return candidates.compactMap { $0 }
            .first { !$0.isEmpty && FileManager.default.isExecutableFile(atPath: $0) } ?? "/bin/sh"
    }()

    // -i so the shell reads the user's rc files and behaves like their terminal.
    package static let arguments = ["-i"]

    package static var environment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "xterm-256color"
        environment["TERM_PROGRAM"] = "TeyaCodeStation"
        environment["PATH"] = ProcessManager.searchPath
        environment["LANG"] = environment["LANG"] ?? "en_US.UTF-8"
        return environment
    }
}

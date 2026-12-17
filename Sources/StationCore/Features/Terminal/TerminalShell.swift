import Foundation

// The shell a terminal runs, the same in the drawer on this Mac and in a shell a remote
// client opens.
package enum TerminalShell {
    package static let path: String = {
        // The login shell is what the user actually configured; fall back to zsh, the
        // macOS default, when the environment does not say.
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        return FileManager.default.isExecutableFile(atPath: shell) ? shell : "/bin/zsh"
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

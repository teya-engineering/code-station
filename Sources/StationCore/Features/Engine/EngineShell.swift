import Foundation

// A shell this Mac runs for a client on another one, in the folder of the session the
// client has open. Nothing draws it here: its output goes out over the socket as it
// arrives, and the client's keys come back in. It is started like a terminal tab, so it
// reads the user's own shell setup and is hung up with the rest when the app quits.
@MainActor
package final class EngineShell {
    package let sessionID: UUID
    private var pty: PTY?
    private var output: TerminalOutputBuffer?
    private let onOutput: (Data) -> Void
    private let onExit: (Int32) -> Void
    package init(sessionID: UUID, onOutput: @escaping (Data) -> Void, onExit: @escaping (Int32) -> Void) {
        self.sessionID = sessionID
        self.onOutput = onOutput
        self.onExit = onExit
    }

    // Output is gathered for a frame before it goes, so a busy command sends a few
    // large messages rather than one per read. The buffer is bounded, so a client that
    // cannot keep up slows the command rather than the app holding its output.
    package func start(in directory: String, columns: Int, rows: Int, registry: ShellRegistry = .shared) throws {
        let output = TerminalOutputBuffer()
        self.output = output
        let pty = PTY(
            registry: registry,
            onOutput: { [weak self] data in
                guard output.append(data) else { return }
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(16))
                    guard let self else {
                        output.close()
                        return
                    }
                    self.flush(output)
                }
            },
            onExit: { [weak self] status in
                Task { @MainActor in self?.exited(output, status: status) }
            })
        do {
            try pty.start(shell: TerminalShell.path, arguments: TerminalShell.arguments,
                          directory: directory, environment: TerminalShell.environment,
                          columns: columns, rows: rows)
        } catch {
            output.close()
            self.output = nil
            throw error
        }
        self.pty = pty
    }

    package func write(_ data: Data) {
        pty?.write(data)
    }

    package func resize(columns: Int, rows: Int) {
        pty?.resize(columns: columns, rows: rows)
    }

    package func stop() {
        output?.close()
        output = nil
        pty?.stop()
        pty = nil
    }

    private func flush(_ output: TerminalOutputBuffer) {
        guard self.output === output else { return }
        let data = output.drain()
        if !data.isEmpty { onOutput(data) }
    }

    private func exited(_ output: TerminalOutputBuffer, status: Int32) {
        guard self.output === output else { return }
        flush(output)
        output.close()
        self.output = nil
        pty = nil
        onExit(status)
    }
}

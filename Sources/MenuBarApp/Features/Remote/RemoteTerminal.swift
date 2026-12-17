import AppKit
import Foundation
import Observation
import SwiftTerm
import StationCore

// A shell that runs on the other machine, in the open session's folder, drawn here. The
// screen and its scrollback live in a surface on this Mac, so switching pages keeps them;
// only the bytes cross the link. Keys typed here go over to the shell as they are.
@MainActor
@Observable
final class RemoteTerminal {
    let sessionID: String
    private(set) var isRunning = true
    private(set) var exitStatus: Int32?

    @ObservationIgnored let surface: TerminalSurface
    @ObservationIgnored private let send: (RemoteCommand) -> Void

    init(sessionID: String, scrollback: Int = Preferences.terminalScrollback.read(),
         send: @escaping (RemoteCommand) -> Void) {
        self.sessionID = sessionID
        self.send = send
        surface = TerminalSurface(frame: NSRect(x: 0, y: 0, width: 800, height: 300))
        surface.setScrollback(scrollback)
        surface.terminalDelegate = self
        surface.onClear = { [weak self] in self?.clear() }
    }

    var size: (columns: Int, rows: Int) {
        let screen = surface.terminalDimensions
        return (screen.cols, screen.rows)
    }

    func receive(_ data: Data) {
        surface.feed(byteArray: ArraySlice([UInt8](data)))
    }

    func ended(status: Int32) {
        isRunning = false
        exitStatus = status
    }

    private func clear() {
        surface.resetToInitialState()
        surface.setNeedsDisplay(surface.bounds)
    }
}

extension RemoteTerminal: TerminalViewDelegate {
    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        guard isRunning else { return }
        send(RemoteCommand(type: .terminalInput, sessionID: sessionID, data: Data(data).base64EncodedString()))
    }

    // The shell over there wraps lines to the size of the screen here, so it is told
    // whenever the screen changes.
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        guard isRunning else { return }
        send(RemoteCommand(type: .resizeTerminal, sessionID: sessionID, columns: newCols, rows: newRows))
    }

    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

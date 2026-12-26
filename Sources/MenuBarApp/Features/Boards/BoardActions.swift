import AppKit
import SwiftUI
import StationCore

// What can be done to a board from its More button, wherever that button stands: on the
// board's own page and on its row in the Message boards list. Both menus are built here,
// so they never drift apart.
@MainActor
enum BoardActions {
    // `open` is left out on the board's own page. `post` and `rename` start the work
    // where the menu stands: in place on the page, or by opening the page from the list.
    static func menu(for board: MessageBoard, boards: MessageBoardStore, store: ProjectStore,
                     dialogs: DialogPresenter, note: TransientNote, open: (() -> Void)? = nil,
                     post: @escaping () -> Void, rename: @escaping () -> Void,
                     deleted: @escaping () -> Void = {}) -> [MenuEntry] {
        var entries: [MenuEntry] = []
        if let open { entries.append(.item("Open the board", icon: "arrow.right", action: open)) }
        entries += [
            .item("Post a message", icon: "square.and.pencil", action: post),
        ]
        // The main board keeps the name and prompt the app gives it.
        if !board.isMain {
            entries += [
                .item("Rename", icon: "pencil", action: rename),
                .item("Copy the prompt", icon: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(board.prompt, forType: .string)
                    note.show("Prompt copied.", icon: "doc.on.doc")
                }
            ]
        }
        entries += [
            .item("Clear earlier messages", icon: "trash", disabled: board.gone.isEmpty) {
                boards.clearRecord(of: board.id)
                note.show("Cleared. The messages that are up are still there.", icon: "trash")
            },
            .separator
        ]
        if board.isMain {
            // The board that is always there is turned off instead of deleted, and the
            // menu says why the usual way out is missing.
            entries += [
                .item(board.isOff ? "Turn on" : "Turn off", icon: "power") {
                    turn(board, on: board.isOff, boards: boards, note: note)
                },
                .note("\(board.name) \(MessageBoardWords.mainCannotBeDeleted)")
            ]
        } else {
            entries.append(.item("Delete board…", kind: .destructive, icon: "trash") {
                BoardRail.askDelete(board, boards: boards, store: store, dialogs: dialogs, deleted: deleted)
            })
        }
        return entries
    }

    // Turning the main board off or on needs no dialog, since nothing comes down and it
    // is one click to take back. The note says what new sessions will hear from now on.
    static func turn(_ board: MessageBoard, on: Bool, boards: MessageBoardStore, note: TransientNote) {
        boards.setOff(!on, for: board.id)
        guard let now = boards.board(board.id) else { return }
        note.show(MessageBoardWords.turned(now), icon: "power", staysFor: .seconds(4))
    }
}

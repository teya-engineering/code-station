import SwiftUI
import StationCore

// What the New session sheet has ticked. It holds the boards left out rather than the
// ones kept, so a board turned on while the sheet is open starts ticked like the rest.
struct BoardSessionPick: Equatable {
    var tells = true
    var unticked: Set<UUID> = []

    func known(of boards: [MessageBoard]) -> [MessageBoard] {
        tells ? boards.filter { !unticked.contains($0.id) } : []
    }

    func choice(of boards: [MessageBoard]) -> SessionBoardChoice {
        let ids = known(of: boards).map(\.id)
        return SessionBoardChoice(known: ids, skipped: boards.map(\.id).filter { !ids.contains($0) })
    }

    func footerLine(of boards: [MessageBoard]) -> String {
        MessageBoardWords.willKnow(known(of: boards).map(\.name), placeHasBoards: !boards.isEmpty)
    }
}

extension MessageBoardStore {
    // Records the sheet's choice for a session that has just been made. With no choice
    // the session keeps the default, which is every board of its place.
    func sessionCreated(_ sessionID: UUID, with choice: SessionBoardChoice?) {
        guard let choice else { return }
        sessionCreated(sessionID, knowing: choice.known, skipping: choice.skipped)
    }
}

// The boards a new session will know about, in the New session sheet: a tick for each
// board of the project or workspace, and one switch to leave them all out.
struct BoardSessionBox: View {
    let boards: [MessageBoard]
    // What a board made just for this place is called here, such as "This project".
    let ownLabel: String
    @Binding var pick: BoardSessionPick

    @Environment(MessageBoardStore.self) private var store: MessageBoardStore?
    @Environment(ProjectStore.self) private var projects: ProjectStore?

    private static let switchedOff: Double = 0.4

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Toggle(isOn: $pick.tells) {
                HStack(spacing: Space.md) {
                    BoardTile()
                    Text("Message boards")
                        .font(Typography.body.weight(.semibold))
                        .fixedSize()
                    Text("The session will know about these from the start.")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            .toggleStyle(.appSwitch)
            .accessibilityLabel("Tell this session about the boards")

            VStack(spacing: Space.xxs) {
                ForEach(boards) { row($0) }
            }
            // The rows reach past the text edge, so the ticks line up with the tile above
            // while the hover wash still has room around them.
            .padding(.horizontal, -Space.md)
            .opacity(pick.tells ? 1 : Self.switchedOff)
            .disabled(!pick.tells)
            .motion(Motion.control, value: pick.tells)
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(cornerRadius: Radius.floating)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Message boards")
    }

    private func row(_ board: MessageBoard) -> some View {
        Toggle(isOn: ticked(board.id)) {
            HStack(spacing: Space.md) {
                BoardTile(side: BoardMetrics.rowTile, tint: tint(of: board))
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(board.name)
                        .font(Typography.label)
                        .lineLimit(1)
                    standing(of: board)
                }
                Spacer(minLength: Space.md)
                Text((board.isShared ? "Shared by \(board.places.count)" : ownLabel).uppercased())
                    .capsText()
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(minHeight: ControlHeight.lg)
            // The checkbox sits at the top of its row. This puts it level with the
            // middle of a row that is two lines tall.
            .alignmentGuide(.top) { $0[VerticalAlignment.center] - Space.md }
        }
        .toggleStyle(.appCheckbox)
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.xs)
        .hoverFill()
    }

    private func standing(of board: MessageBoard) -> some View {
        Text(MessageBoardWords.messages(board.messages.count))
            .font(Typography.data)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private func ticked(_ id: UUID) -> Binding<Bool> {
        Binding(get: { !pick.unticked.contains(id) },
                set: { on in
                    if on { pick.unticked.remove(id) } else { pick.unticked.insert(id) }
                })
    }

    private func tint(of board: MessageBoard) -> Theme.ProjectTint {
        guard let store, let projects else { return Theme.boardTint }
        return store.tint(of: board, in: projects)
    }
}

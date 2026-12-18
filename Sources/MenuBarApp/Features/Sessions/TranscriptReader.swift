import SwiftUI
import StationCore

// Hands its content one conversation. A reply that streams in redraws what is built
// here and nothing around it, so a pane keeps its header, tabs and composer still by
// reading the messages only through one of these.
struct TranscriptReader<Content: View>: View {
    @Environment(ProjectStore.self) private var store
    let sessionID: UUID
    @ViewBuilder let content: ([ChatMessage]) -> Content

    var body: some View {
        content(store.messages(of: sessionID))
    }
}

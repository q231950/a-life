import ALifeClient
import ALifeSharedUI
import SwiftUI

/// The conversation's toolbar: Stop, and More with the model, Auto approve
/// and Start over. Both are always there, so the toolbar doesn't shift as
/// the character starts and stops; each reads only what it needs, in a
/// view of its own.
struct MinimalConversationToolbar: ToolbarContent {
    let session: AgentSession

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            MinimalStopButton(session: session)
        }
        ToolbarItem(placement: .primaryAction) {
            MinimalMoreMenu(session: session)
        }
    }
}

/// Stops the character, while it has a job under way: running, stopped to
/// ask you something (which withdraws the request), or paused by the usage
/// limit (which calls off its carrying on when the limit resets).
struct MinimalStopButton: View {
    @Environment(ServerConnection.self) private var server
    let session: AgentSession

    var body: some View {
        let _ = Self.printChangesIfAsked()
        Button("Stop", systemImage: "stop.fill") {
            Task { await session.interrupt() }
        }
        .disabled(!session.hasJobUnderWay || server.phase != .live)
        .help("Stop \(session.name)")
    }
}

/// The More menu: the model the character runs on, Auto approve, and Start
/// over. The model and Auto approve work while it waits for you, or for the
/// usage limit, too.
struct MinimalMoreMenu: View {
    @Environment(ServerConnection.self) private var server
    let session: AgentSession

    var body: some View {
        let _ = Self.printChangesIfAsked()
        Menu {
            if !server.models.isEmpty {
                ModelMenu(session: session, options: server.models)
            }
            Toggle("Auto approve", systemImage: "checkmark.shield", isOn: session.autoApproveIsOn)
            Divider()
            Button("Start over", systemImage: "arrow.counterclockwise", role: .destructive) {
                Task { await session.startOver() }
            }
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
        .disabled(server.phase != .live)
    }
}

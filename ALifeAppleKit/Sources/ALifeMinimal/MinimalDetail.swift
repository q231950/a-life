import ALifeClient
import ALifeSharedUI
import SwiftUI

/// The column beside the list: the conversation with the character you
/// picked, or, with nobody picked, a line saying to pick someone, with Show
/// the Lot under it where the app offers it, so someone who has only known
/// the lot can find it again.
///
/// Waiting for you is in its toolbar, whoever is picked, so it can be
/// reached from any conversation, and on a Mac and an iPad from the list
/// beside it. The calls are under the toolbar (`MinimalCallBars`).
struct MinimalDetail: View {
    @Environment(ServerConnection.self) private var server
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = Self.printChangesIfAsked()
        Group {
            if let id = model.selectedID, let session = server.session(id) {
                // A fresh one for each character, so a half-typed message can't
                // end up with someone it wasn't meant for.
                MinimalConversationDetail(session: session)
                    .id(session.id)
            } else {
                MinimalNobodyPicked()
            }
        }
        // Under the toolbar, over whatever is open, so a call can be taken
        // whoever is picked.
        .safeAreaInset(edge: .top, spacing: 0) {
            MinimalCallBars()
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                WaitingForYouButton()
            }
        }
    }
}

/// The calls, as on the lot, without the ringing handset: the call you
/// took while the character tells you what you missed, with Hang up, and
/// the first character calling you, with Take and Decline (or the first
/// missed call, with Call back and Decline). Taking a call opens that
/// character's conversation as it starts to speak. Nothing at all while
/// there are no calls, so the conversation doesn't move down for them.
struct MinimalCallBars: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let narrator = model.narrator
        if !narrator.calls.isEmpty || narrator.callInProgress != nil {
            VStack(spacing: 8) {
                OngoingCallBar()
                IncomingCallBar(take: take(callFrom:), decline: { model.decline(callFrom: $0) })
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }

    /// Answers a character's call, or calls it back, and opens its
    /// conversation. Taken first: opening it would clear a missed call
    /// before it could be called back.
    private func take(callFrom id: String) {
        model.narrator.take(callFrom: id)
        model.select(id)
    }
}

/// What the detail says with nobody picked.
struct MinimalNobodyPicked: View {
    @Environment(\.showTheLot) private var showTheLot

    var body: some View {
        ContentUnavailableView {
            Label("Pick a character", systemImage: "person.crop.circle")
        } description: {
            Text("Pick someone in the list to see how they're getting on.")
        } actions: {
            if let showTheLot {
                Button("Show the Lot") { showTheLot() }
            }
        }
    }
}

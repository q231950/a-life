import ALifeClient
import ALifeSharedUI
import SwiftUI

/// The column beside the list: the conversation with the character you
/// picked, or, with nobody picked, a line saying to pick someone, with Show
/// the Lot under it where the app offers it, so someone who has only known
/// the lot can find it again.
struct MinimalDetail: View {
    @Environment(ServerConnection.self) private var server
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = Self.printChangesIfAsked()
        if let id = model.selectedID, let session = server.session(id) {
            // A fresh one for each character, so a half-typed message can't
            // end up with someone it wasn't meant for.
            MinimalConversationDetail(session: session)
                .id(session.id)
        } else {
            MinimalNobodyPicked()
        }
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

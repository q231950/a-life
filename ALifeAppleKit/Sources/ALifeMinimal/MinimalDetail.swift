import ALifeClient
import SwiftUI

/// The column beside the list: who you picked, or, with nobody picked, a
/// line saying to pick someone, with Show the Lot under it where the app
/// offers it, so someone who has only known the lot can find it again.
///
/// For now it only says who you picked; their conversation comes here next.
struct MinimalDetail: View {
    @Environment(ServerConnection.self) private var server
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = Self.printChangesIfAsked()
        if let id = model.selectedID, let session = server.session(id) {
            MinimalPicked(session: session)
        } else {
            MinimalNobodyPicked()
        }
    }
}

/// Who you picked, and what they're up to.
struct MinimalPicked: View {
    let session: AgentSession

    var body: some View {
        ContentUnavailableView {
            Label(session.name, systemImage: "bubble.left.and.bubble.right")
        } description: {
            Text(session.statusText)
        }
        .navigationTitle(session.name)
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

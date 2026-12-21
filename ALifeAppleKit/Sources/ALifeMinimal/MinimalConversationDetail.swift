import ALifeClient
import ALifeSharedUI
import SwiftUI

/// The conversation with the character you picked, using the whole height
/// of the column: what was said, its tool calls, its requests with Allow
/// and Deny, the files handed over either way, and at the bottom the field
/// for what to say next, with the paperclip. Its name and what it is up to
/// are in the title, and Stop and More in the toolbar.
///
/// It is the shared conversation, with nothing added: the Builder and the
/// Conservationist get the same as everyone else. It reads nothing of the
/// character itself; the title, the toolbar and the history each read
/// what they show, so a change to how full its session is draws the
/// subtitle again, not what was said.
struct MinimalConversationDetail: View {
    let session: AgentSession

    var body: some View {
        let _ = Self.printChangesIfAsked()
        ConversationView(session: session, showsControls: false)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .modifier(MinimalConversationTitle(session: session))
            .toolbar {
                MinimalConversationToolbar(session: session)
            }
    }
}

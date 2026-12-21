import ALifeClient
import ALifeSharedUI
import ALifeVoice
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
///
/// While you talk to it out loud, the talk bar takes the message field's
/// place; while you talk out loud to someone else, it sits above the field,
/// so End is always at hand.
struct MinimalConversationDetail: View {
    @Environment(VoiceConversation.self) private var voice: VoiceConversation?
    let session: AgentSession

    var body: some View {
        let _ = Self.printChangesIfAsked()
        ConversationView(session: session, showsControls: false, showsMessageField: voice?.partnerID != session.id)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                TalkBarSlot(sessionID: session.id)
            }
            .modifier(MinimalConversationTitle(session: session))
            .toolbar {
                MinimalConversationToolbar(session: session)
            }
    }
}

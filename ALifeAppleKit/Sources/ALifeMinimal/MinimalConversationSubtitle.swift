import ALifeClient
import ALifeSharedUI
import SwiftUI

/// The conversation's title, the character's name, with a subtitle under
/// it (`MinimalConversationSubtitle`): the Mac's `navigationSubtitle`, and
/// on an iPhone and an iPad a second line in the middle of the navigation
/// bar. The character's avatar, if it wears one, is beside the name: on a
/// Mac at the start of the toolbar, and on an iPhone and an iPad in front
/// of it.
struct MinimalConversationTitle: ViewModifier {
    @Environment(ServerConnection.self) private var server
    let session: AgentSession

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .navigationTitle(session.name)
            .navigationSubtitle(MinimalConversationSubtitle.line(for: session, among: server.models))
            .toolbar {
                if server.avatar(session.avatar) != nil {
                    ToolbarItem(placement: .navigation) {
                        CharacterAvatar(session.avatar, size: 22)
                    }
                }
            }
        #else
        content
            .navigationTitle(session.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 8) {
                        CharacterAvatar(session.avatar, size: 28)
                        VStack(spacing: 0) {
                            Text(session.name)
                                .scaledFont(.headline)
                            MinimalConversationSubtitle(session: session)
                                .scaledFont(.caption)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        #endif
    }
}

/// What the character is up to, how full its session is and the model it
/// runs on, in one line: "Working: Bash · 84k of 167k until compacting ·
/// Opus 5.5". In orange while it waits for your answer, as its row is.
///
/// It reads only those, so it is drawn again when they change, and the
/// conversation under it isn't.
struct MinimalConversationSubtitle: View {
    @Environment(ServerConnection.self) private var server
    let session: AgentSession

    var body: some View {
        let _ = Self.printChangesIfAsked()
        Text(Self.line(for: session, among: server.models))
            .foregroundStyle(session.isWaitingForYou ? Color.orange : Color.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
    }

    /// The line for `session`, with its model named as `models` name it.
    static func line(for session: AgentSession, among models: [ModelOption]) -> String {
        var parts = [session.statusText]
        if let context = session.context, let tokens = context.tokensText {
            switch context.measure {
            case .some(.compaction): parts.append("\(tokens) until compacting")
            case .some(.window): parts.append("\(tokens), no auto-compact")
            case .none: parts.append("\(tokens) in context")
            }
        }
        parts.append(session.modelName(among: models))
        return parts.joined(separator: " · ")
    }
}

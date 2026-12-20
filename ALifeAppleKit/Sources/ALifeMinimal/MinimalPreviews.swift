import ALifeClient
import ALifeFakes
import SwiftUI

// The Minimal interface with the sample characters, and no server, network
// or microphone behind it, which also shows it needs nothing it isn't
// handed. Only previews go in a *Previews.swift file: it is the one kind of
// file in the package that may import ALifeFakes
// (scripts/check-module-boundaries.sh).

/// The Minimal interface on `server`, with `id` picked, and the app's
/// actions set unless `withActions` is false.
@MainActor
private func minimal(_ server: ServerConnection, picking id: String? = nil, withActions: Bool = true) -> some View {
    let model = AppModel(server: server, speechEngine: RecordingSpeechEngine())
    model.select(id)
    return MinimalRootView()
        .environment(server)
        .environment(model)
        .environment(\.showSettings, withActions ? MinimalAction({}) : nil)
        .environment(\.showTheLot, withActions ? MinimalAction({}) : nil)
}

/// A connection with no server behind it, as it is before one is set
/// (`connected`) or while it is connecting.
@MainActor
private func noServer(connected: Bool) -> ServerConnection {
    let server = ServerConnection(
        serverURLStore: InMemoryServerURLStore(),
        accessTokenStore: InMemoryAccessTokenStore(),
        logSeenStore: InMemoryLogSeenStore()
    )
    // With no address, connecting only says it needs a server.
    if connected { server.connect() }
    return server
}

#Preview("Everyone") {
    minimal(FakeServer.connection())
}

#Preview("Someone picked") {
    minimal(FakeServer.connection(), picking: SampleCharacters.waitingForYou.id)
}

#Preview("Dark, large text") {
    minimal(FakeServer.connection())
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.xxxLarge)
}

#Preview("Without the app's actions") {
    minimal(FakeServer.connection(), withActions: false)
}

#Preview("There's no one here") {
    minimal(FakeServer.connection(with: []))
}

#Preview("No server yet") {
    minimal(noServer(connected: true))
}

#Preview("Connecting") {
    minimal(noServer(connected: false))
}

/// A character who has handed over a file and been handed one, with a
/// request it asked and you allowed, and one with nothing said yet.
private let withFiles = SampleCharacters.state(id: "scribe", name: "Scribe", color: "#3BB5A0", [
    .conversationStarted(conversationID: "scribe-1"),
    .message(Message(id: "scribe-m1", kind: .user, speaker: "You", text: "Here's the plan for the garden.")),
    .uploaded(Upload(id: "scribe-u1", filename: "garden.png", contentType: "image/png", size: 182_000,
                     speaker: "You", path: "/uploads/scribe-1/garden.png")),
    .statusChanged(.running, stopReason: nil),
    .approvalRequested(Approval(id: "scribe-p1", toolName: "Bash", input: "ls uploads", toolUseID: "scribe-t1")),
    .approvalResolved(approvalID: "scribe-p1", outcome: .allowed),
    .uploaded(Upload(id: "scribe-u2", filename: "notes.md", contentType: "text/markdown", size: 2_400,
                     speaker: "Scribe", path: "/uploads/scribe-1/notes.md")),
    .message(Message(id: "scribe-m2", kind: .agent, speaker: "Scribe", text: "I've written **notes** on it for you.")),
    .statusChanged(.idle, stopReason: .endTurn),
])

private let newcomer = SampleCharacters.state(id: "newcomer", name: "Newcomer", [])

/// The conversation with the character `state` is, on its own in a
/// navigation stack, as the detail column shows it.
@MainActor
private func conversation(_ state: SessionState, with others: [SessionState] = []) -> some View {
    let server = FakeServer.connection(with: [state] + others)
    return NavigationStack {
        MinimalConversationDetail(session: server.session(state.id)!)
    }
    .environment(server)
}

#Preview("Conversation, working") {
    conversation(SampleCharacters.running)
}

#Preview("Conversation, waiting for you") {
    conversation(SampleCharacters.waitingForYou)
}

#Preview("Conversation, paused by the usage limit") {
    conversation(SampleCharacters.pausedByUsageLimit)
}

#Preview("Conversation, with files") {
    conversation(withFiles)
}

#Preview("Conversation, nothing said yet") {
    conversation(newcomer)
}

#Preview("Conversation, dark, large text") {
    conversation(SampleCharacters.waitingForYou)
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.xxxLarge)
}

#Preview("Rows") {
    let server = FakeServer.connection()
    List {
        ForEach(server.sessions, id: \.id) { session in
            MinimalCharacterRow(id: session.id)
        }
    }
    .environment(server)
}

#Preview("Rows, dark, large text") {
    let server = FakeServer.connection()
    List {
        ForEach(server.sessions, id: \.id) { session in
            MinimalCharacterRow(id: session.id)
        }
    }
    .environment(server)
    .preferredColorScheme(.dark)
    .dynamicTypeSize(.xxxLarge)
}

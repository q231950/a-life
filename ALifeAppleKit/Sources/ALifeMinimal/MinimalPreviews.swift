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

/// The sample characters, the first two wearing avatars, and the third one
/// the server hasn't sent, so it shows its shirt's dot.
private var wearingAvatars: [SessionState] {
    let avatars = ["bolt", "fang", "nobody"]
    return SampleCharacters.all.enumerated().map { index, state in
        var state = state
        state.avatar = avatars.indices.contains(index) ? avatars[index] : nil
        return state
    }
}

#Preview("Everyone, some wearing avatars") {
    minimal(FakeServer.connection(with: wearingAvatars), picking: SampleCharacters.running.id)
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

#Preview("Calls") {
    // The Gardener finished a job you didn't have open, and calls; the
    // Scout finished one while you were away, and left a missed call.
    let server = FakeServer.connection()
    let model = AppModel(server: server, speechEngine: RecordingSpeechEngine())
    model.select(SampleCharacters.running.id)
    let reply = { (id: String) in Message(id: "\(id)-call", kind: .agent, speaker: id, text: "All done.") }
    model.narrator.listen(to: [
        Narrator.Speaker(id: SampleCharacters.idle.id, messages: [reply(SampleCharacters.idle.id)]),
        Narrator.Speaker(id: SampleCharacters.withHelpers.id, messages: [], finishedWhileAway: [reply(SampleCharacters.withHelpers.id)]),
    ], inEarshot: [])
    return MinimalRootView()
        .environment(server)
        .environment(model)
        .environment(\.narrator, model.narrator)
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
    .environment(AppModel(server: server, speechEngine: RecordingSpeechEngine()))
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

#Preview("Conversation, with helpers") {
    conversation(SampleCharacters.withHelpers)
}

#Preview("Conversation, nothing said yet") {
    conversation(newcomer)
}

#Preview("Conversation, dark, large text") {
    conversation(SampleCharacters.waitingForYou)
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.xxxLarge)
}

/// Every sample character's row, in a list of their own.
@MainActor
private func rows() -> some View {
    let server = FakeServer.connection()
    return List {
        ForEach(server.sessions, id: \.id) { session in
            MinimalCharacterRow(id: session.id)
        }
    }
    .environment(server)
    .environment(AppModel(server: server, speechEngine: RecordingSpeechEngine()))
}

#Preview("Rows") {
    rows()
}

#Preview("Rows, dark, large text") {
    rows()
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.xxxLarge)
}

/// A reading of the 5-hour window, `used` of it, taken `minutesAgo`, that
/// resets in 2 hours 14 minutes.
private func usage(_ used: Double?, readMinutesAgo minutesAgo: Double = 2) -> Usage {
    let now = Date()
    return Usage(window: UsageWindow(
        utilization: used,
        resetsAt: now.addingTimeInterval((2 * 60 + 14) * 60),
        readAt: now.addingTimeInterval(-minutesAgo * 60)
    ))
}

/// The usage row on its own, for `usage`.
@MainActor
private func usageRow(_ usage: Usage) -> some View {
    VStack {
        Spacer()
        MinimalUsageRow()
    }
    .environment(FakeServer.connection(usage: usage))
}

#Preview("Usage") {
    usageRow(usage(0.42))
}

#Preview("Usage, nearly full") {
    usageRow(usage(0.93))
}

#Preview("Usage, an old reading") {
    usageRow(usage(0.42, readMinutesAgo: 45))
}

#Preview("Usage, not known how much") {
    usageRow(usage(nil))
}

#Preview("Usage, dark, large text") {
    usageRow(usage(0.75))
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.xxxLarge)
}

#Preview("Everyone, with the usage") {
    minimal(FakeServer.connection(usage: usage(0.42)))
}

/// The sample characters, with two things in the log from while you were
/// away that you haven't seen.
@MainActor
private func withSomethingNew() -> ServerConnection {
    let server = FakeServer.connection()
    server.log.record(.reply, "The tulips are up.", sessionID: "gardener", name: "Gardener", isWhileAway: true)
    server.log.record(.jobDone, "Finished the job", sessionID: "gardener", name: "Gardener", isWhileAway: true)
    return server
}

#Preview("Something new in the log") {
    minimal(withSomethingNew())
}

#Preview("The log") {
    let server = withSomethingNew()
    MinimalLog()
        .environment(server)
        .environment(AppModel(server: server, speechEngine: RecordingSpeechEngine()))
}

#Preview("The log button") {
    let server = withSomethingNew()
    MinimalLogButton()
        .padding()
        .environment(server)
        .environment(AppModel(server: server, speechEngine: RecordingSpeechEngine()))
}

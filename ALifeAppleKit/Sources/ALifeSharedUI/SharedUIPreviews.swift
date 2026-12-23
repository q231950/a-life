import ALifeClient
import ALifeFakes
import SwiftUI

// The shared views with the sample characters, and no server, network or
// microphone behind them, which also shows they need nothing they aren't
// handed. Only previews go in a *Previews.swift file: it is the one kind of
// file in the package that may import ALifeFakes
// (scripts/check-module-boundaries.sh).

/// A sample character's session on `server`.
@MainActor
private func sample(_ state: SessionState, on server: ServerConnection) -> AgentSession {
    server.session(state.id)!
}

#Preview("Conversation, working") {
    let server = FakeServer.connection()
    ConversationView(session: sample(SampleCharacters.running, on: server), historyMaxHeight: 300)
        .environment(server)
        .padding()
}

#Preview("Conversation, waiting for you") {
    let server = FakeServer.connection()
    ConversationView(session: sample(SampleCharacters.waitingForYou, on: server), historyMaxHeight: 300)
        .environment(server)
        .padding()
}

#Preview("Conversation, with an accessory, large text", traits: .sizeThatFitsLayout) {
    let server = FakeServer.connection()
    ConversationView(session: sample(SampleCharacters.idle, on: server)) { startMessage in
        Button("Ask about the roses") { startMessage("How are the roses?") }
    }
    .environment(server)
    .environment(\.textScale, 1.5)
    .dynamicTypeSize(.xxxLarge)
    .padding()
}

#Preview("Statuses and auto approve") {
    let server = FakeServer.connection()
    VStack(alignment: .leading, spacing: 12) {
        ForEach(server.sessions, id: \.id) { session in
            HStack {
                CharacterStatus(session: session)
                Spacer()
                AutoApproveToggle(session: session)
            }
        }
    }
    .environment(server)
    .padding()
}

#Preview("Missed calls", traits: .sizeThatFitsLayout) {
    let server = FakeServer.connection()
    let model = AppModel(server: server, speechEngine: RecordingSpeechEngine())
    model.narrator.listen(to: ["builder", "gardener"].map { id in
        let reply = Message(id: "\(id)-reply", kind: .agent, speaker: id, text: "All done.")
        return Narrator.Speaker(id: id, messages: [], finishedWhileAway: [reply])
    }, inEarshot: [])
    return VStack {
        OngoingCallBar()
        IncomingCallBar(take: { _ in }, decline: { model.decline(callFrom: $0) })
    }
    .environment(server)
    .environment(\.narrator, model.narrator)
    .frame(width: 360)
    .padding()
}

#Preview("Log") {
    EventLogView { _ in }
        .environment(FakeServer.connection())
}

#Preview("Rings", traits: .sizeThatFitsLayout) {
    HStack {
        ShareRing(share: 0.42, percent: 42, band: .plenty)
        ShareRing(share: 0.75, percent: 75, band: .getting)
        ShareRing(share: 0.95, percent: 95, band: .nearlyFull)
        ShareRing(share: nil, percent: nil, band: nil, placeholder: "–")
    }
    .padding()
}

#Preview("Avatars") {
    let server = FakeServer.connection()
    AvatarPickerView(session: sample(SampleCharacters.waitingForYou, on: server))
        .environment(server)
}

/// `state`, wearing the avatar `avatar`.
private func wearing(_ avatar: String, _ state: SessionState) -> SessionState {
    var state = state
    state.avatar = avatar
    return state
}

#Preview("Conversation, wearing an avatar") {
    let builder = wearing("bolt", SampleCharacters.waitingForYou)
    let server = FakeServer.connection(with: [builder])
    ConversationView(session: sample(builder, on: server), historyMaxHeight: 300)
        .environment(server)
        .padding()
}

#Preview("Every sample avatar, big", traits: .sizeThatFitsLayout) {
    LazyVGrid(columns: Array(repeating: GridItem(.fixed(96)), count: 4)) {
        ForEach(SampleAvatars.all) { avatar in
            PixelAvatarView(avatar)
                .frame(width: 96, height: 96)
        }
    }
    .padding()
}

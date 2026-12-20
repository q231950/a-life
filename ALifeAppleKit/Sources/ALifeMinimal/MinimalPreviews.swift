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

import ALifeAPI
@_spi(Fakes) import ALifeClient
import Foundation

/// A `ServerConnection` with characters in it and no server behind it, for
/// tests and previews only. Nothing it is asked to do reaches a network:
/// sending a message, say, only sets the session's `lastError`.
@MainActor
public enum FakeServer {
    /// A live connection to no server, with `sessions` in it, each as its
    /// own `AgentSession`, and `avatars` to draw and pick from.
    public static func connection(
        with sessions: [SessionState] = SampleCharacters.all,
        usage: Usage = Usage(),
        avatars: [Avatar] = SampleAvatars.all
    ) -> ServerConnection {
        let server = ServerConnection(
            serverURLStore: InMemoryServerURLStore(),
            accessTokenStore: InMemoryAccessTokenStore(),
            logSeenStore: InMemoryLogSeenStore()
        )
        server.show(sessions, usage: usage, avatars: avatars)
        return server
    }

    /// Puts `sessions` on `server` as if it had reconnected and found them:
    /// characters still there keep their `AgentSession`, and are brought up
    /// to date.
    public static func show(_ sessions: [SessionState], on server: ServerConnection, usage: Usage = Usage()) {
        server.show(sessions, usage: usage)
    }

    /// Has `events` happen to `session`, in order, as the server would send
    /// them at `time`, as if the front end had been following it then: a
    /// helper sent off at `time` is out since then.
    public static func happen(_ events: [SessionEvent], to session: AgentSession, at time: Date) {
        for event in events {
            session.takeIn(event, at: time)
        }
    }
}

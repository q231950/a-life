import Foundation
@testable import ALifeClient

extension AgentSession {
    /// A character called `name`, with `events` applied in order, as the
    /// server would send them.
    static func character(_ id: String, _ name: String, _ events: SessionEvent...) -> AgentSession {
        let session = AgentSession(SessionState(id: id, name: name))
        for event in events {
            session.happen(event)
        }
        return session
    }

    /// Applies `event` as the next one the server sends, at `time` if given.
    func happen(_ event: SessionEvent, at time: Date? = nil) {
        apply(EventEnvelope(seq: state.lastSeq + 1, event: event, time: time))
    }
}

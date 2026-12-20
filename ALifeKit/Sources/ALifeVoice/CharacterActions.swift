import ALifeClient
import Foundation

/// What the voice conversation does to a character: send it what you said,
/// answer its requests, stop it, and turn its auto approve on or off. The
/// app's goes to the server through the character's `AgentSession`; the
/// tests' writes down what it was asked.
@MainActor
public protocol CharacterActions {
    /// Sends `text` to `session`, as spoken, so the server notes it may have
    /// been misheard. Returns whether it was sent; if not, the session's
    /// `lastError` says why.
    func send(_ text: String, to session: AgentSession) async -> Bool
    /// Answers `approval`, one of `session`'s requests.
    func respond(to approval: Approval, allow: Bool, in session: AgentSession) async
    /// Stops whatever `session`'s character is doing.
    func interrupt(_ session: AgentSession) async
    /// Turns auto approve on or off for `session`'s character.
    func setAutoApprove(_ enabled: Bool, for session: AgentSession) async
}

/// The characters' sessions, as the server has them: what you say goes as
/// a message through Siri (`MessageOrigin.siri`), exactly as a typed one
/// does otherwise.
public struct SessionActions: CharacterActions {
    /// Made anywhere, as a default argument too: it holds nothing.
    public nonisolated init() {}

    public func send(_ text: String, to session: AgentSession) async -> Bool {
        await session.send(text, via: .siri)
    }

    public func respond(to approval: Approval, allow: Bool, in session: AgentSession) async {
        await session.respond(to: approval, allow: allow)
    }

    public func interrupt(_ session: AgentSession) async {
        await session.interrupt()
    }

    public func setAutoApprove(_ enabled: Bool, for session: AgentSession) async {
        await session.setAutoApprove(enabled)
    }
}

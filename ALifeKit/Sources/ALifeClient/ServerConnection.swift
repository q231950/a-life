import Foundation
import Observation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A front end's connection to an a-life-server, and the sessions it hosts:
/// one per character.
///
/// The sessions live on the server and keep going whether or not a front end
/// is attached. This object follows each one's event stream and offers an
/// `AgentSession` per character to observe and talk to.
@MainActor
@Observable
public final class ServerConnection {
    public enum Phase: Equatable, Sendable {
        /// No server address stored yet.
        case needsServer
        /// The server wants a device token, and there is none or it is wrong.
        case needsToken
        case disconnected
        case connecting
        /// Up to date and following every session.
        case live
        /// The connection failed or dropped; trying again. Carries the reason.
        case reconnecting(String)
    }

    public private(set) var phase: Phase = .disconnected
    public private(set) var serverURL: URL?
    /// This device's token stored for this server, if any.
    public private(set) var accessToken: String?
    /// Whether the server says it wants a token: `nil` until it has
    /// said, and from servers from before they had one, which want none.
    public private(set) var tokenRequired: Bool?
    /// One per character, in the order the server lists them. Only set
    /// when the characters change, not on every reconnect.
    public private(set) var sessions: [AgentSession] = []
    /// Everyone you can talk to, in alphabetical order of their names, each
    /// with its slot, its place in the server's order, which its room and
    /// shirt still go by. Kept, rather than sorted by whoever reads it, and
    /// only set when the order changes, which is when someone joins, leaves
    /// or is renamed.
    public private(set) var sessionsByName: [(slot: Int, session: AgentSession)] = []
    /// Who is working, who is idle and who is waiting for you, kept up to
    /// date as the characters change.
    public let cast: Cast
    /// What the characters have built and planted on the lot. Empty until
    /// the server says, and for servers from before there was anything to
    /// build.
    public private(set) var lot = Lot()
    /// Whether the lot's latest change happened while this front end was
    /// following it, rather than being what it was sent on connecting, so
    /// what went up while it was away doesn't all pop up at once.
    public private(set) var lotIsNews = false
    /// How much of Claude's 5-hour usage window is used, as the server last
    /// heard. No window until the server has read one, and for servers from
    /// before it told.
    public private(set) var usage = Usage()
    /// The models a character can be switched to, strongest first, for the
    /// model picker. Empty until the server says, and for servers from before
    /// characters had models.
    public private(set) var models: [ModelOption] = []
    /// Every avatar a character can wear, as the server keeps them, the
    /// robots and then the monsters, to draw and to pick from. Empty until
    /// the server says, and for servers from before characters had avatars.
    public private(set) var avatars: [Avatar] = []
    /// What the characters have been up to, to look back on, including what
    /// they did while you were away.
    public let log: EventLog

    @ObservationIgnored private let serverURLStore: any ServerURLStoring
    @ObservationIgnored private let accessTokenStore: any AccessTokenStoring
    @ObservationIgnored private let urlSession: URLSession
    @ObservationIgnored private var client: ALifeServerClient?
    @ObservationIgnored private var runTask: Task<Void, Never>?

    public init(
        serverURLStore: any ServerURLStoring = UserDefaultsServerURLStore(),
        accessTokenStore: any AccessTokenStoring = InMemoryAccessTokenStore(),
        urlSession: URLSession = .shared,
        logSeenStore: any LogSeenStoring = UserDefaultsLogSeenStore()
    ) {
        self.serverURLStore = serverURLStore
        self.accessTokenStore = accessTokenStore
        self.urlSession = urlSession
        log = EventLog(seenStore: logSeenStore)
        cast = Cast()
        serverURL = serverURLStore.load()
        accessToken = serverURL.flatMap { accessTokenStore.load(for: $0) }
    }

    /// A client for the server at `url`, with the access token stored for
    /// it, on this connection's `URLSession` unless `urlSession` is given.
    public func client(for url: URL, urlSession: URLSession? = nil) -> ALifeServerClient {
        ALifeServerClient(baseURL: url, token: accessTokenStore.load(for: url), urlSession: urlSession ?? self.urlSession)
    }

    /// A client for the server this connection is set to, if it has one.
    public var serverClient: ALifeServerClient? {
        serverURL.map { client(for: $0) }
    }

    /// Where the server offers the voice model the characters speak with,
    /// if there is a server. See `ALifeServerClient.voiceModelURL`.
    public var voiceModelURL: URL? {
        serverURL.map { ALifeServerClient(baseURL: $0).voiceModelURL }
    }

    /// The avatar with `id`, such as a character's `avatar`, if the server
    /// has sent it; `nil` for none, or one it hasn't, when a front end shows
    /// what it would without one.
    public func avatar(_ id: String?) -> Avatar? {
        guard let id else { return nil }
        return avatars.first { $0.id == id }
    }

    /// The session with this id, if the server has one.
    public func session(_ id: String) -> AgentSession? {
        sessions.first { $0.id == id }
    }

    /// The session with `id`, or the first one if there's no such session,
    /// as the lot picks who you talk to: there, nobody picked means the
    /// first character.
    public func session(selectedBy id: String?) -> AgentSession? {
        sessions.first { $0.id == id } ?? sessions.first
    }

    // MARK: Keeping the order

    /// Works out the alphabetical order and the cast again, setting each
    /// only if it is different. Each session calls it when it changes.
    func sessionsChanged() {
        let byName = Cast.byName(sessions)
        if !Self.isSame(byName, as: sessionsByName) { sessionsByName = byName }
        cast.update(byName: byName)
    }

    private static func isSame(_ one: [(slot: Int, session: AgentSession)], as other: [(slot: Int, session: AgentSession)]) -> Bool {
        one.count == other.count && zip(one, other).allSatisfy { $0.slot == $1.slot && $0.session === $1.session }
    }

    /// Sets `sessions` to `new`, unless it is the same characters already.
    private func setSessions(_ new: [AgentSession]) {
        guard new.count != sessions.count || zip(new, sessions).contains(where: { $0 !== $1 }) else { return }
        sessions = new
        sessionsChanged()
    }

    // MARK: Connecting

    /// Starts following the server's sessions, and keeps trying until
    /// `disconnect()` is called. Safe to call again at any time.
    public func connect() {
        disconnect()
        guard let serverURL else {
            phase = .needsServer
            return
        }
        let client = self.client(for: serverURL)
        self.client = client
        phase = .connecting
        runTask = Task { [weak self] in await self?.run(client) }
    }

    public func disconnect() {
        runTask?.cancel()
        runTask = nil
        client = nil
        for session in sessions {
            session.client = nil
        }
        phase = .disconnected
    }

    /// Stores the server's address and connects to it. Returns `false`, and
    /// changes nothing, if `text` isn't an http or https URL. An empty string
    /// forgets the stored address.
    @discardableResult
    public func setServerURL(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var url: URL?
        if !text.isEmpty {
            guard let parsed = URL(string: text), let scheme = parsed.scheme?.lowercased(),
                  ["http", "https"].contains(scheme), parsed.host != nil else { return false }
            url = parsed
        }
        serverURLStore.save(url)
        serverURL = url
        accessToken = url.flatMap { accessTokenStore.load(for: $0) }
        tokenRequired = nil
        disconnect()
        setSessions([])
        lot = Lot()
        lotIsNews = false
        usage = Usage()
        models = []
        avatars = []
        log.clear()
        connect()
        return true
    }

    /// Stores this device's token for the server this connection is set to, and
    /// connects again with it. An empty string forgets the stored one. Does
    /// nothing without a server.
    public func setAccessToken(_ text: String) {
        guard let serverURL else { return }
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        accessTokenStore.save(token.isEmpty ? nil : token, for: serverURL)
        accessToken = token.isEmpty ? nil : token
        connect()
    }

    // MARK: Blueprints

    /// Puts down a blueprint for a new building, for every front end: see
    /// `ALifeServerClient.drawBlueprint(_:)`. It shows on the lot once the
    /// lot comes back with it. Throws if there's no server, or the server
    /// refuses it, such as with a 409 when the lot has changed.
    @discardableResult
    public func drawBlueprint(_ request: DrawBlueprintRequest) async throws -> Blueprint {
        guard let client else { throw ALifeClientError.server(status: 0, reason: "Not connected to a server") }
        return try await client.drawBlueprint(request)
    }

    /// Tears up a blueprint, for every front end: see
    /// `ALifeServerClient.tearUpBlueprint(_:)`.
    public func tearUpBlueprint(_ blueprintID: String) async throws {
        guard let client else { throw ALifeClientError.server(status: 0, reason: "Not connected to a server") }
        try await client.tearUpBlueprint(blueprintID)
    }

    /// Whether the lot changed under a blueprint that was being put down,
    /// as the server says with a 409: its place should be worked out again.
    public nonisolated static func isConflict(_ error: Error) -> Bool {
        guard let error = error as? ALifeClientError, case .server(let status, _) = error else { return false }
        return status == 409
    }

    /// Starts every session over, for every front end.
    public func startEverySessionOver() async {
        for session in sessions {
            await session.startOver()
        }
    }

    // MARK: Following the sessions

    private func run(_ client: ALifeServerClient) async {
        // Whether the server wants a token, which it says to anyone.
        Task { [weak self] in
            if let health = try? await client.health() { self?.tokenRequired = health.tokenRequired ?? false }
        }
        var delay: UInt64 = 1
        while !Task.isCancelled {
            var reason = "The server closed the connection."
            var connectedAt: Date?
            do {
                // Everything as it is now, taken on in one go. It is read
                // again after every drop, in case the server restarted with
                // other characters.
                let initial = try await initialState(client)
                try Task.checkCancellation() // disconnected meanwhile
                adopt(initial)
                // The models, which the server may take a few seconds to
                // learn when it has just started, so they don't hold up the
                // rest.
                Task { [weak self] in
                    guard let models = try? await client.models(), !models.isEmpty else { return }
                    if self?.models != models { self?.models = models }
                }
                // The avatars, which don't hold up the rest either.
                Task { [weak self] in
                    guard let avatars = try? await client.avatars(), !avatars.isEmpty else { return }
                    if self?.avatars != avatars { self?.avatars = avatars }
                }
                // Each session is followed from where this front end had
                // got to before: what it missed, which the snapshot has
                // already, only goes to the log, and what comes after the
                // snapshot is live.
                var streams: [(AgentSession, AsyncThrowingStream<EventEnvelope, Error>)] = []
                for session in sessions {
                    let stream = try await client.events(
                        of: session.id,
                        conversationID: session.followsFrom.conversationID,
                        after: session.followsFrom.after
                    )
                    streams.append((session, stream))
                }
                let lotChanges = try await followLot(client)
                let usageChanges = try await followUsage(client)
                let rosterChanges = try await followRoster(client)
                if streams.isEmpty {
                    reason = "The server has no sessions."
                } else {
                    phase = .live
                    connectedAt = Date()
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        for (session, stream) in streams {
                            group.addTask { @MainActor in
                                for try await envelope in stream {
                                    session.apply(envelope)
                                }
                            }
                        }
                        if let lotChanges {
                            group.addTask { @MainActor [weak self] in
                                for try await lot in lotChanges where lot != self?.lot {
                                    self?.lotIsNews = true
                                    self?.lot = lot
                                }
                            }
                        }
                        if let usageChanges {
                            group.addTask { @MainActor [weak self] in
                                for try await usage in usageChanges where usage != self?.usage {
                                    self?.usage = usage
                                }
                            }
                        }
                        if let rosterChanges {
                            group.addTask { @MainActor [weak self] in
                                for try await roster in rosterChanges {
                                    // The first roster is who is there already, and the same.
                                    if let self, roster.sessions != self.sessions.map(\.id) { throw RosterChanged() }
                                }
                            }
                        }
                        // When one stream ends, start over with all of them.
                        _ = try await group.next()
                        group.cancelAll()
                    }
                }
            } catch is RosterChanged {
                // An agent joined or left: take everything on again at once.
                continue
            } catch ALifeClientError.server(status: 401, reason: _) {
                // No use trying again until there is another token.
                if Task.isCancelled { return }
                phase = .needsToken
                return
            } catch {
                reason = error.localizedDescription
            }
            if Task.isCancelled { return }
            phase = .reconnecting(reason)
            // Back off, unless the connection that just ended had held for a while.
            if let connectedAt, Date().timeIntervalSince(connectedAt) > 10 { delay = 1 }
            try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            delay = min(delay * 2, 10)
        }
    }

    /// The lot's changes, starting with what is on it now, or `nil` if the
    /// server is from before there was anything to build.
    private func followLot(_ client: ALifeServerClient) async throws -> AsyncThrowingStream<Lot, Error>? {
        do {
            return try await client.lotChanges()
        } catch ALifeClientError.server(status: 404, reason: _) {
            return nil
        }
    }

    /// Who is on the lot, starting with who is there now, or `nil` if the
    /// server is from before agents could join and leave while it ran.
    private func followRoster(_ client: ALifeServerClient) async throws -> AsyncThrowingStream<Roster, Error>? {
        do {
            return try await client.rosterChanges()
        } catch ALifeClientError.server(status: 404, reason: _) {
            return nil
        }
    }

    /// The usage's changes, starting with what it is now, or `nil` if the
    /// server is from before it told.
    private func followUsage(_ client: ALifeServerClient) async throws -> AsyncThrowingStream<Usage, Error>? {
        do {
            return try await client.usageChanges()
        } catch ALifeClientError.server(status: 404, reason: _) {
            return nil
        }
    }

    /// Everything on the server as it is now: from its init call, or, from
    /// servers from before there was one, its list of sessions, which has
    /// every session in full too, with the lot and the usage left as they
    /// are for their streams to bring.
    private func initialState(_ client: ALifeServerClient) async throws -> InitialState {
        do {
            return try await client.initialState()
        } catch ALifeClientError.server(status: 404, reason: _) {
            return InitialState(sessions: try await client.sessions(), lot: lot, usage: usage)
        }
    }

    /// Takes on everything in `initial` at once: `sessions` match the
    /// server's, each as it is now, keeping the same `AgentSession` for the
    /// ones that are still there, and the lot and the usage are as it says.
    private func adopt(_ initial: InitialState) {
        setSessions(initial.sessions.map { snapshot in
            let kept = session(snapshot.id) ?? AgentSession(SessionState(id: snapshot.id, name: snapshot.name, color: snapshot.color))
            kept.log = log
            kept.catchUp(to: snapshot)
            kept.client = client
            kept.connection = self
            return kept
        })
        // Any of them may have changed in catching up.
        sessionsChanged()
        if lot != initial.lot {
            lotIsNews = false
            lot = initial.lot
        }
        if usage != initial.usage { usage = initial.usage }
    }
}

// MARK: For previews and tests

extension ServerConnection {
    /// Takes on `sessions` as if a server had sent them, with no server and
    /// no network, and says it is live. For `ALifeFakes`, whose sample
    /// characters fill a connection for previews and tests.
    /// `avatars` are the ones the server would have sent.
    @_spi(Fakes)
    public func show(_ sessions: [SessionState], usage: Usage = Usage(), avatars: [Avatar]? = nil) {
        adopt(InitialState(sessions: sessions, lot: lot, usage: usage))
        if let avatars, avatars != self.avatars { self.avatars = avatars }
        phase = .live
    }
}

/// Who is on the lot isn't what a front end follows: it needs to take on everything again.
private struct RosterChanged: Error {}


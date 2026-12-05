import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A character on the lot as Siri, Shortcuts and the widgets need to know
/// it: who it is and what it is doing, without its conversation.
public struct LotAgent: Codable, Equatable, Identifiable, Sendable {
    /// The session's id, such as `builder`. It never changes.
    public var id: String
    public var name: String
    /// The shirt, as `#RRGGBB`.
    public var color: String?
    /// What the character is for, in a line, as the agents file says. `nil`
    /// if it has none, and from servers from before they said.
    public var about: String?
    /// What it is doing, in a few words: "Free", "Working: Edit", "Waiting
    /// for you".
    public var status: String
    /// Whether it has nothing to do right now, and so is free to take a task.
    public var isFree: Bool

    public init(id: String, name: String, color: String? = nil, about: String? = nil, status: String = "Free", isFree: Bool = true) {
        self.id = id
        self.name = name
        self.color = color
        self.about = about
        self.status = status
        self.isFree = isFree
    }

    /// The agent a session describes.
    public init(_ state: SessionState) {
        self.init(AgentSummary(state))
    }

    /// The agent a summary describes.
    public init(_ summary: AgentSummary) {
        id = summary.id
        name = summary.name
        color = summary.color
        about = summary.about
        if summary.isWaitingForYou {
            status = "Waiting for you"
            isFree = false
        } else if summary.status == .running {
            status = summary.activity.map { "Working: \($0)" } ?? "Working"
            isFree = false
        } else if summary.stopReason == .usageLimit {
            status = "Waiting for the usage limit"
            isFree = false
        } else {
            status = "Free"
            isFree = true
        }
    }
}

/// Who was on the lot when the server last answered, and everyone who has
/// been, so a saved shortcut can still name an agent who has left.
public struct AgentCache: Codable, Equatable, Sendable {
    /// Every agent seen so far, those on the lot at `savedAt` first.
    public var known: [LotAgent]
    /// The ids of those on the lot at `savedAt`.
    public var onTheLot: [String]
    public var savedAt: Date

    public init(known: [LotAgent], onTheLot: [String], savedAt: Date) {
        self.known = known
        self.onTheLot = onTheLot
        self.savedAt = savedAt
    }
}

/// Where `AgentDirectory` keeps what it last heard.
public protocol AgentCacheStoring: Sendable {
    func load() -> AgentCache?
    /// Stores `cache`, or forgets the stored one when `cache` is `nil`.
    func save(_ cache: AgentCache?)
}

/// Keeps the cache in memory only. For tests and previews.
public final class InMemoryAgentCacheStore: AgentCacheStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var cache: AgentCache?

    public init(_ cache: AgentCache? = nil) { self.cache = cache }

    public func load() -> AgentCache? { lock.withLock { cache } }
    public func save(_ cache: AgentCache?) { lock.withLock { self.cache = cache } }
}

/// Who is on the lot, as far as it can be told now.
public struct AgentListing: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        /// The server answered just now.
        case live
        /// The server couldn't be reached: this is what it said last.
        case cached
        /// There is no server set, or it can't be reached and has never said.
        case none
    }

    /// The characters on the lot, in the server's order.
    public var agents: [LotAgent]
    /// When the server said so, if this isn't live.
    public var asOf: Date?
    public var source: Source

    public var isLive: Bool { source == .live }
}

/// An agent looked up by its id.
public struct AgentLookup: Equatable, Sendable {
    public var agent: LotAgent
    /// Whether it is on the lot, as far as it can be told. Not once it has
    /// left, though its name is still known.
    public var isOnTheLot: Bool
    /// When the server said so, if the server couldn't be asked.
    public var asOf: Date?
}

/// Who is on the lot, for Siri, Shortcuts, widgets and the share sheet,
/// which don't follow the lot's streams the way the app does. It asks the
/// server with a short timeout, so that a server that is out of reach (no
/// Tailscale) is told at once, and keeps the last answer, so the
/// characters can still be named.
///
/// It reads `GET /v1/agents`, which is small, and, from a server from before
/// it had one, `GET /v1/sessions`, which sends every conversation whole.
public struct AgentDirectory: Sendable {
    private let serverURL: any ServerURLStoring
    private let tokens: any AccessTokenStoring
    private let cache: any AgentCacheStoring
    private let urlSession: URLSession
    private let now: @Sendable () -> Date

    /// A session that gives up on the server after five seconds.
    public static let quickSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 15
        return URLSession(configuration: configuration)
    }()

    public init(
        serverURL: any ServerURLStoring,
        tokens: any AccessTokenStoring = InMemoryAccessTokenStore(),
        cache: any AgentCacheStoring = InMemoryAgentCacheStore(),
        urlSession: URLSession = AgentDirectory.quickSession,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.serverURL = serverURL
        self.tokens = tokens
        self.cache = cache
        self.urlSession = urlSession
        self.now = now
    }

    /// Who is on the lot: from the server, or, if it can't be reached, as
    /// it was when it last said.
    public func roster() async -> AgentListing {
        if let live = await fetch() {
            return AgentListing(agents: live, asOf: nil, source: .live)
        }
        guard let saved = cache.load() else { return AgentListing(agents: [], asOf: nil, source: .none) }
        let onTheLot = saved.known.filter { saved.onTheLot.contains($0.id) }
        return AgentListing(agents: onTheLot, asOf: saved.savedAt, source: .cached)
    }

    /// The agent with this id, even one that has left the lot since, for
    /// the name of a saved shortcut. `nil` if it was never known.
    public func agent(withID id: String) async -> AgentLookup? {
        if let live = await fetch() {
            if let agent = live.first(where: { $0.id == id }) {
                return AgentLookup(agent: agent, isOnTheLot: true, asOf: nil)
            }
            return cache.load()?.known.first { $0.id == id }.map { AgentLookup(agent: $0, isOnTheLot: false, asOf: nil) }
        }
        guard let saved = cache.load(), let agent = saved.known.first(where: { $0.id == id }) else { return nil }
        return AgentLookup(agent: agent, isOnTheLot: saved.onTheLot.contains(id), asOf: saved.savedAt)
    }

    /// The characters on the lot as the server lists them: from its brief
    /// list, or from every session in full if it is from before it had one.
    private func agents(of client: ALifeServerClient) async -> [LotAgent]? {
        do {
            return try await client.agents().map { LotAgent($0) }
        } catch ALifeClientError.server(status: 404, reason: _) {
            return try? await client.sessions().map { LotAgent($0) }
        } catch {
            return nil
        }
    }

    /// Asks the server, and remembers what it said. `nil` if there is no
    /// server or it didn't answer.
    private func fetch() async -> [LotAgent]? {
        guard let url = serverURL.load() else { return nil }
        let client = ALifeServerClient(baseURL: url, token: tokens.load(for: url), urlSession: urlSession)
        guard let live = await agents(of: client) else { return nil }
        let liveIDs = Set(live.map(\.id))
        let before = cache.load()?.known ?? []
        cache.save(AgentCache(
            known: live + before.filter { !liveIDs.contains($0.id) },
            onTheLot: live.map(\.id),
            savedAt: now()
        ))
        return live
    }
}

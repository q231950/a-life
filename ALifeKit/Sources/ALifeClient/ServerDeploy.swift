import Foundation
import Observation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Deploying the server you're connected to from the app, for Settings:
/// whether it can be, asking for one, and how it is going, with the commit
/// the server runs. The server's machine does the deploying (see Updating in
/// a-life-server/README.md). The server goes down while it is built again
/// and restarted, so this keeps the last status it had while the server
/// can't be reached, and keeps asking until it is back and says how it went.
@MainActor
@Observable
public final class ServerDeploy {
    public enum Phase: Equatable, Sendable {
        /// There's no server to ask.
        case noServer
        /// Asking the server for the first time.
        case looking
        /// `status` is what the server last said.
        case known
        /// The server is from before it could be deployed from the app.
        case notOffered
        /// The server couldn't be reached, for this reason, such as while it
        /// restarts; `status` is the last it said.
        case unreachable(String)
    }

    /// How often it asks while a deploy is under way, and otherwise.
    public static let quickly: Duration = .seconds(3)
    public static let slowly: Duration = .seconds(30)

    public private(set) var phase: Phase = .looking
    /// What the server last said, kept while it can't be reached.
    public private(set) var status: DeployStatus?
    /// Whether a deploy is being asked for just now.
    public private(set) var isAsking = false
    /// Why the last deploy asked for from here was refused, if it was.
    public private(set) var refusal: String?

    @ObservationIgnored private let server: ServerConnection
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var serverURL: URL?

    /// `sleep` waits between one look and the next, and `now` is the time;
    /// tests hand in their own.
    public init(
        server: ServerConnection,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.server = server
        self.sleep = sleep
        self.now = now
    }

    /// Whether a deploy is under way, as the server last said: asked for
    /// and not started yet, or running. While the server restarts, that is
    /// what it said before it went.
    public var isUnderWay: Bool {
        status?.isUnderWay(at: now()) ?? false
    }

    /// Whether a deploy is under way and the server can't be reached, which
    /// is most likely it restarting.
    public var isRestarting: Bool {
        guard isUnderWay, case .unreachable = phase else { return false }
        return true
    }

    /// Whether a deploy can be asked for now.
    public var canDeploy: Bool {
        phase == .known && status?.isAvailable == true && !isUnderWay && !isAsking
    }

    /// Asks the server how it stands.
    public func refresh() async {
        guard let client = clientForCurrentServer() else { return }
        let asked = serverURL
        do {
            let answer = try await client.deployStatus()
            guard asked == serverURL else { return } // changed servers meanwhile
            status = answer
            phase = .known
        } catch ALifeClientError.server(status: 404, reason: _) {
            guard asked == serverURL else { return }
            status = nil
            phase = .notOffered
        } catch {
            guard asked == serverURL else { return }
            phase = .unreachable(error.localizedDescription)
        }
    }

    /// Asks the server's machine to deploy the latest `main`. What the
    /// server says if it won't is in `refusal`.
    public func deploy() async {
        guard !isAsking, let client = clientForCurrentServer() else { return }
        let asked = serverURL
        isAsking = true
        refusal = nil
        defer { isAsking = false }
        do {
            let answer = try await client.requestDeploy()
            guard asked == serverURL else { return }
            status = answer
            phase = .known
        } catch ALifeClientError.server(status: _, reason: let reason) {
            guard asked == serverURL else { return }
            refusal = reason
            await refresh()
        } catch {
            guard asked == serverURL else { return }
            refusal = error.localizedDescription
        }
    }

    /// Keeps asking, quickly while a deploy is under way and slowly
    /// otherwise, until the task it runs in is cancelled, as when Settings
    /// closes.
    public func follow() async {
        while !Task.isCancelled {
            await refresh()
            do {
                try await sleep(isUnderWay ? Self.quickly : Self.slowly)
            } catch {
                return
            }
        }
    }

    /// The client for the server the connection is set to now, forgetting
    /// what was known of the one before if it has changed.
    private func clientForCurrentServer() -> ALifeServerClient? {
        if server.serverURL != serverURL {
            serverURL = server.serverURL
            status = nil
            refusal = nil
            phase = .looking
        }
        guard let client = server.serverClient else {
            phase = .noServer
            return nil
        }
        return client
    }
}

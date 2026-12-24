import Foundation

/// Whether the server can be deployed from the app, and how the last deploy
/// went, as `GET /v1/deploy` answers and `POST /v1/deploy` answers once it
/// has asked for one. A deploy pulls the latest `main` on the machine the
/// server runs on, builds the server again and restarts it; the machine
/// does that itself, and says how it went in a status file the server reads,
/// so it outlasts the server going down on the way. Dates are in seconds
/// since 1970 on the wire.
public struct DeployStatus: Codable, Equatable, Sendable {
    /// Whether this server can be deployed from the app: only with the
    /// folder it shares with the machine it runs on (`ALIFE_DEPLOY_DIR`),
    /// and only while it can write there.
    public var isAvailable: Bool
    /// Why it can't be, if it can't, in a sentence to show.
    public var unavailableReason: String?
    /// The commit the running server was built from, if its image was built
    /// by `pull-and-build.sh`, which says.
    public var builtFrom: String?
    /// When a deploy was asked for that the machine hasn't started yet.
    public var requestedAt: Date?
    /// The last deploy the machine says it ran, or is running, if any.
    public var last: DeployRun?

    public init(
        isAvailable: Bool, unavailableReason: String? = nil, builtFrom: String? = nil, requestedAt: Date? = nil, last: DeployRun? = nil
    ) {
        self.isAvailable = isAvailable
        self.unavailableReason = unavailableReason
        self.builtFrom = builtFrom
        self.requestedAt = requestedAt
        self.last = last
    }

    /// How long a request may wait for the machine to start it before
    /// another may take its place, such as when the machine wasn't watching
    /// for it.
    public static let requestGoesStaleAfter: TimeInterval = 10 * 60
    /// How long a deploy may say it is running before it counts as stuck,
    /// such as when the machine was rebooted halfway, and another may be
    /// asked for. The machine's own lock still keeps two from running.
    public static let runGoesStaleAfter: TimeInterval = 3 * 60 * 60

    /// Whether a deploy has been asked for and hasn't finished at `now`:
    /// waiting for the machine to start it, or running, unless it has
    /// waited or run so long it has surely stopped.
    public func isUnderWay(at now: Date = Date()) -> Bool {
        isWaitingForTheMachine(at: now) || isRunning(at: now)
    }

    /// Whether a deploy asked for hasn't been started by the machine at
    /// `now`, and hasn't waited too long for it.
    public func isWaitingForTheMachine(at now: Date = Date()) -> Bool {
        guard let requestedAt else { return false }
        return now.timeIntervalSince(requestedAt) < Self.requestGoesStaleAfter
    }

    /// Whether the last deploy is running at `now`, and hasn't been for so
    /// long it has surely stopped.
    public func isRunning(at now: Date = Date()) -> Bool {
        guard let last, last.state == .running else { return false }
        return last.startedAt.map { now.timeIntervalSince($0) < Self.runGoesStaleAfter } ?? true
    }

    private enum CodingKeys: String, CodingKey {
        case isAvailable = "available"
        case unavailableReason = "unavailable_reason"
        case builtFrom = "built_from"
        case requestedAt = "requested_at"
        case last
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isAvailable = try container.decodeIfPresent(Bool.self, forKey: .isAvailable) ?? false
        unavailableReason = try container.decodeIfPresent(String.self, forKey: .unavailableReason)
        builtFrom = try container.decodeIfPresent(String.self, forKey: .builtFrom)
        requestedAt = try container.decodeIfPresent(Double.self, forKey: .requestedAt).map(Date.init(timeIntervalSince1970:))
        // A run this front end can't read is as good as none.
        last = (try? container.decodeIfPresent(DeployRun.self, forKey: .last)) ?? nil
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isAvailable, forKey: .isAvailable)
        try container.encodeIfPresent(unavailableReason, forKey: .unavailableReason)
        try container.encodeIfPresent(builtFrom, forKey: .builtFrom)
        try container.encodeIfPresent(requestedAt?.timeIntervalSince1970, forKey: .requestedAt)
        try container.encodeIfPresent(last, forKey: .last)
    }
}

/// One deploy, as the machine the server runs on says it went.
public struct DeployRun: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case running
        /// It pulled, built and started the server again.
        case finished
        case failed
        /// One this version doesn't know.
        case unknown

        public init(from decoder: Decoder) throws {
            self = State(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    public var state: State
    public var startedAt: Date?
    public var finishedAt: Date?
    /// The commit it deployed, once it has pulled.
    public var commit: String?
    /// How `pull-and-build.sh` exited, once it has.
    public var exitCode: Int?
    /// What it says went wrong, or how it went, in a sentence.
    public var message: String?
    /// The last lines of its log, oldest first.
    public var log: [String]

    public init(
        state: State, startedAt: Date? = nil, finishedAt: Date? = nil, commit: String? = nil, exitCode: Int? = nil, message: String? = nil,
        log: [String] = []
    ) {
        self.state = state
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.commit = commit
        self.exitCode = exitCode
        self.message = message
        self.log = log
    }

    private enum CodingKeys: String, CodingKey {
        case state
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case commit
        case exitCode = "exit_code"
        case message
        case log
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        state = try container.decodeIfPresent(State.self, forKey: .state) ?? .unknown
        startedAt = try container.decodeIfPresent(Double.self, forKey: .startedAt).map(Date.init(timeIntervalSince1970:))
        finishedAt = try container.decodeIfPresent(Double.self, forKey: .finishedAt).map(Date.init(timeIntervalSince1970:))
        commit = try container.decodeIfPresent(String.self, forKey: .commit)
        exitCode = try container.decodeIfPresent(Int.self, forKey: .exitCode)
        message = try container.decodeIfPresent(String.self, forKey: .message)
        log = try container.decodeIfPresent([String].self, forKey: .log) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(state, forKey: .state)
        try container.encodeIfPresent(startedAt?.timeIntervalSince1970, forKey: .startedAt)
        try container.encodeIfPresent(finishedAt?.timeIntervalSince1970, forKey: .finishedAt)
        try container.encodeIfPresent(commit, forKey: .commit)
        try container.encodeIfPresent(exitCode, forKey: .exitCode)
        try container.encodeIfPresent(message, forKey: .message)
        try container.encode(log, forKey: .log)
    }
}

@_exported import ALifeAPI
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum ALifeClientError: Error, Equatable, LocalizedError {
    /// The server answered with a non-2xx status.
    case server(status: Int, reason: String)

    public var errorDescription: String? {
        switch self {
        case .server(let status, let reason): return "\(reason) (HTTP \(status))"
        }
    }
}

/// The HTTP calls an a-life-server offers.
public struct ALifeServerClient: Sendable {
    private let baseURL: URL
    private let token: String?
    private let urlSession: URLSession

    /// `token` is this device's token for the server: every request, the
    /// event streams and uploads included, sends it as
    /// `Authorization: Bearer`. A server that doesn't get one it knows
    /// answers 401.
    public init(baseURL: URL, token: String? = nil, urlSession: URLSession = .shared) {
        self.baseURL = baseURL
        self.token = token.flatMap { $0.isEmpty ? nil : $0 }
        self.urlSession = urlSession
    }

    /// Whether the server is there, and whether it wants a device token.
    /// The only call that never needs one.
    public func health() async throws -> ServerHealth {
        try JSONDecoder().decode(ServerHealth.self, from: await send("GET", "/health"))
    }

    /// Everything on the server as it is right now: every session, the lot
    /// and the usage, to take on in one go. A 404 from servers from before
    /// they offered it.
    public func initialState() async throws -> InitialState {
        try JSONDecoder().decode(InitialState.self, from: await send("GET", "/v1/init"))
    }

    /// Who is on the lot in brief, one entry per character, as it is right
    /// now: no conversations, so it is small and quick. A 404 from servers
    /// from before they offered it; `sessions()` has the same characters.
    public func agents() async throws -> [AgentSummary] {
        try JSONDecoder().decode([AgentSummary].self, from: await send("GET", "/v1/agents"))
    }

    /// How one character is set up, as the server runs it: its instructions,
    /// helper, workspace and tools. A 404 from servers from before they
    /// offered it, and for a character that isn't on the lot.
    public func configuration(of sessionID: String) async throws -> AgentConfiguration {
        try JSONDecoder().decode(AgentConfiguration.self, from: await send("GET", "/v1/agents/\(sessionID)/configuration"))
    }

    /// Every session on the server, one per character, as it is right now.
    public func sessions() async throws -> [SessionState] {
        try JSONDecoder().decode([SessionState].self, from: await send("GET", "/v1/sessions"))
    }

    /// One session as the server knows it right now.
    public func state(of sessionID: String) async throws -> SessionState {
        try JSONDecoder().decode(SessionState.self, from: await send("GET", path(sessionID)))
    }

    /// Says something to a session's character. It works while the character
    /// is busy, too: the character takes it up at its next step. Refused
    /// while the character waits for an approval.
    /// `attachments` are the ids of files uploaded to go with it, which the
    /// character is handed with what you say; with some, `text` may be empty.
    /// `id` is one you choose for the message (a UUID): the server gives the
    /// message that id and adds nothing for an id it has already, so trying
    /// again is safe. `via` says how it got here, if not from the app's own
    /// message field.
    ///
    /// Returns what the server says it made of it, or `nil` from a server
    /// from before it said, which answers with nothing.
    @discardableResult
    public func sendMessage(
        _ text: String, attachments: [String] = [], id: String? = nil, via: MessageOrigin? = nil, to sessionID: String
    ) async throws -> SentMessage? {
        let answer = try await send(
            "POST", path(sessionID, "messages"), body: SendMessageRequest(text: text, attachments: attachments, id: id, via: via)
        )
        return try? JSONDecoder().decode(SentMessage.self, from: answer)
    }

    /// Uploads a file to a session's conversation, to go with a message:
    /// the server keeps it for as long as the conversation lasts, and
    /// answers with what it kept, whose id `sendMessage` takes. Nothing
    /// shows in the conversation until the message is sent. The server
    /// refuses files over `Upload.maxSize`.
    public func upload(_ data: Data, filename: String, contentType: String, to sessionID: String) async throws -> Upload {
        var request = makeRequest("POST", path(sessionID, "uploads"), query: [URLQueryItem(name: "filename", value: filename)])
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        // A big file over a slow connection takes a while.
        request.timeoutInterval = 300
        return try JSONDecoder().decode(Upload.self, from: await perform(request))
    }

    /// Where a file handed over in a session's conversation is, for as long
    /// as the conversation lasts. Fetching it from this address alone is
    /// refused by a server that wants its access token: use `uploadedFile`.
    public func uploadURL(_ uploadID: String, in sessionID: String) -> URL {
        baseURL.appendingPathComponent(path(sessionID, "uploads", uploadID))
    }

    /// A file handed over in a session's conversation, as the server keeps
    /// it. A 404 once the conversation has been started over.
    public func uploadedFile(_ uploadID: String, in sessionID: String) async throws -> Data {
        try await send("GET", path(sessionID, "uploads", uploadID))
    }

    /// Stops whatever a session's character is doing.
    public func interrupt(_ sessionID: String) async throws {
        try await send("POST", path(sessionID, "interrupt"))
    }

    /// Answers a tool call that is waiting for approval.
    public func decide(approvalID: String, allow: Bool, in sessionID: String) async throws {
        try await send("POST", path(sessionID, "approvals", approvalID), body: ApprovalDecision(allow: allow))
    }

    /// Turns auto approve on or off in one session: while it's on, the
    /// session's tool calls are allowed without asking.
    public func setAutoApprove(_ enabled: Bool, in sessionID: String) async throws {
        try await send("PUT", path(sessionID, "auto-approve"), body: AutoApproveRequest(enabled: enabled))
    }

    /// Changes the model a session's character runs on, for every front
    /// end: `nil` goes back to the one the agents file gives it.
    public func setModel(_ model: ClaudeModel?, in sessionID: String) async throws {
        try await send("PUT", path(sessionID, "model"), body: ModelChoiceRequest(model: model))
    }

    /// The models a character can be switched to, strongest first, with
    /// the versions they stand for if the server knows them. Ones this
    /// version doesn't know are left out.
    public func models() async throws -> [ModelOption] {
        let data = try await send("GET", "/v1/models")
        return try JSONDecoder().decode([Lossy<ModelOption>].self, from: data).compactMap(\.value)
    }

    /// Every avatar a character can wear, as the server keeps them, for the
    /// front end to draw itself. Ones this version can't read, such as of
    /// a kind it doesn't know, are left out.
    public func avatars() async throws -> [Avatar] {
        let data = try await send("GET", "/v1/avatars")
        return try JSONDecoder().decode([Lossy<Avatar>].self, from: data).compactMap(\.value)
    }

    /// Changes the avatar a session's character wears, for every front end,
    /// by its id: `nil` goes back to the one the agents file gives it.
    public func setAvatar(_ avatar: String?, in sessionID: String) async throws {
        try await send("PUT", path(sessionID, "avatar"), body: AvatarChoiceRequest(avatar: avatar))
    }

    /// Ends a session's conversation and starts an empty one.
    public func startOver(_ sessionID: String) async throws {
        try await send("POST", path(sessionID, "reset"))
    }

    /// Follows a session. Pass what you last saw and the server first sends
    /// everything after it, then live events as they happen; pass nothing and
    /// it starts from the beginning of the session's current conversation.
    /// Returns once the server has accepted the connection. A front end that
    /// has taken on `initialState()` already has everything up to its
    /// `lastSeq`: see `AgentSession` for what it does with those.
    public func events(of sessionID: String, conversationID: String? = nil, after seq: Int = 0) async throws -> AsyncThrowingStream<EventEnvelope, Error> {
        var query = [URLQueryItem(name: "after", value: String(seq))]
        if let conversationID { query.append(URLQueryItem(name: "conversation", value: conversationID)) }
        var request = makeRequest("GET", path(sessionID, "events"), query: query)
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        // An idle timeout. The server sends a heartbeat every few seconds; if
        // it goes quiet this long the stream errors and the caller reconnects.
        request.timeoutInterval = 60
        return try await EventStreamConnection<EventEnvelope>().open(request, configuration: urlSession.configuration)
    }

    /// Everything on the lot that the characters have built and planted.
    public func lot() async throws -> Lot {
        try JSONDecoder().decode(Lot.self, from: await send("GET", "/v1/lot"))
    }

    /// Follows the lot: the server sends what is on it now, then the whole
    /// lot again each time something on it changes. Returns once the server
    /// has accepted the connection.
    public func lotChanges() async throws -> AsyncThrowingStream<Lot, Error> {
        var request = makeRequest("GET", "/v1/lot/events")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 60 // as for a session's events
        return try await EventStreamConnection<Lot>().open(request, configuration: urlSession.configuration)
    }

    /// Puts down a blueprint: keeps `request.area` for a new building,
    /// pushes aside what is in the way as `request.moves` says, and tells the
    /// Builder to build it exactly there. Answers with the blueprint. A 409
    /// if it can't go there, or the lot has changed since the moves were
    /// worked out (see `MakeRoom`), and nothing changes.
    public func drawBlueprint(_ request: DrawBlueprintRequest) async throws -> Blueprint {
        try JSONDecoder().decode(Blueprint.self, from: await send("POST", "/v1/lot/blueprints", body: request))
    }

    /// Tears up a blueprint, so its tiles are free again, and tells the
    /// Builder not to build it. A 404 if it was built or torn up already.
    public func tearUpBlueprint(_ blueprintID: String) async throws {
        try await send("DELETE", "/v1/lot/blueprints/\(blueprintID)")
    }

    /// Follows who is on the lot: the server sends the roster as it is now,
    /// then again each time an agent joins or leaves. Returns once the server
    /// has accepted the connection.
    public func rosterChanges() async throws -> AsyncThrowingStream<Roster, Error> {
        var request = makeRequest("GET", "/v1/sessions/events")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 60 // as for a session's events
        return try await EventStreamConnection<Roster>().open(request, configuration: urlSession.configuration)
    }

    /// How much of Claude's 5-hour usage window is used, as the server last
    /// heard from its characters.
    public func usage() async throws -> Usage {
        try JSONDecoder().decode(Usage.self, from: await send("GET", "/v1/usage"))
    }

    /// Follows the usage: the server sends it as it is now, then again each
    /// time it changes. Returns once the server has accepted the connection.
    public func usageChanges() async throws -> AsyncThrowingStream<Usage, Error> {
        var request = makeRequest("GET", "/v1/usage/events")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 60 // as for a session's events
        return try await EventStreamConnection<Usage>().open(request, configuration: urlSession.configuration)
    }

    /// Registers this device's APNs token, in hex, for notifications when a
    /// character finishes its work, or says it is still here. The server
    /// takes it even while it isn't set up to send: its answer says.
    public func registerDevice(token: String, _ registration: DeviceRegistrationRequest) async throws -> DeviceRegistration {
        try JSONDecoder().decode(DeviceRegistration.self, from: await send("PUT", devicePath(token), body: registration))
    }

    /// Tells the server this device no longer wants notifications.
    public func unregisterDevice(token: String) async throws {
        try await send("DELETE", devicePath(token))
    }

    /// Asks the server to send this device a test notification.
    public func sendTestNotification(token: String) async throws {
        try await send("POST", devicePath(token, "test"))
    }

    /// Whether the server can be deployed from the app, the commit it was
    /// built from, and how the last deploy went. A 404 from servers from
    /// before they offered it.
    public func deployStatus() async throws -> DeployStatus {
        var request = makeRequest("GET", "/v1/deploy")
        // Asked over and over while the server restarts, so it gives up soon.
        request.timeoutInterval = 10
        return try JSONDecoder().decode(DeployStatus.self, from: await perform(request))
    }

    /// Asks the server's machine to deploy the latest `main`: to pull it,
    /// build the server again and restart it, which takes the server away
    /// for a while. Answers with the status, the request in it. A 409 while
    /// one is waiting or running already, and a 503 from a server that
    /// can't be deployed from the app, each with the reason.
    @discardableResult
    public func requestDeploy() async throws -> DeployStatus {
        try JSONDecoder().decode(DeployStatus.self, from: await send("POST", "/v1/deploy"))
    }

    /// Where the server offers the voice model the characters speak with:
    /// a Phonon model bundle, its `bundle.json` and every file it lists, at
    /// the same paths under this address. The server answers 404 for all of
    /// it if it has no model to offer.
    public var voiceModelURL: URL {
        baseURL.appendingPathComponent("v1/voice", isDirectory: true)
    }

    /// The request for one of the voice model's files, by its path in the
    /// bundle (`bundle.json`, or one of the files it lists), with the access
    /// token on it. Whoever downloads the model uses this rather than
    /// `voiceModelURL` alone.
    public func voiceModelRequest(_ path: String) -> URLRequest {
        makeRequest("GET", "/v1/voice/" + path)
    }

    // MARK: Plumbing

    /// `/v1/sessions/{id}`, then `components`.
    private func path(_ sessionID: String, _ components: String...) -> String {
        "/v1/sessions/" + ([sessionID] + components).joined(separator: "/")
    }

    /// `/v1/devices/{token}`, then `components`.
    private func devicePath(_ token: String, _ components: String...) -> String {
        "/v1/devices/" + ([token] + components).joined(separator: "/")
    }

    private func makeRequest(_ method: String, _ path: String, query: [URLQueryItem] = []) -> URLRequest {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    @discardableResult
    private func send(_ method: String, _ path: String) async throws -> Data {
        try await perform(makeRequest(method, path))
    }

    @discardableResult
    private func send(_ method: String, _ path: String, body: some Encodable) async throws -> Data {
        var request = makeRequest(method, path)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return try await perform(request)
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await urlSession.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Self.serverError(status: status, body: data) }
        return data
    }

    static func serverError(status: Int, body: Data) -> ALifeClientError {
        struct Failure: Decodable { let reason: String }
        let reason = (try? JSONDecoder().decode(Failure.self, from: body))?.reason
            ?? String(decoding: body.prefix(300), as: UTF8.self)
        return .server(status: status, reason: reason)
    }
}

/// One of a list, or `nil` if this version can't read it.
private struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

/// One server-sent-events connection, driven by `URLSession` delegate
/// callbacks (which, unlike `URLSession.bytes`, also exist on Linux). Each
/// event's data is one `Element` in JSON.
private final class EventStreamConnection<Element: Decodable & Sendable>: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    // All state is touched only on the session's serial delegate queue.
    private var parser = ServerSentEventParser()
    private var opened: CheckedContinuation<Void, Error>?
    private var events: AsyncThrowingStream<Element, Error>.Continuation?
    private var failureStatus: Int?
    private var failureBody = Data()

    func open(_ request: URLRequest, configuration: URLSessionConfiguration) async throws -> AsyncThrowingStream<Element, Error> {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        let task = session.dataTask(with: request)

        let (stream, continuation) = AsyncThrowingStream<Element, Error>.makeStream()
        continuation.onTermination = { _ in
            task.cancel()
            session.finishTasksAndInvalidate()
        }
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (opened: CheckedContinuation<Void, Error>) in
                    queue.addOperation {
                        self.opened = opened
                        self.events = continuation
                        task.resume()
                    }
                }
            } onCancel: {
                task.cancel()
            }
        } catch {
            continuation.finish()
            throw error
        }
        return stream
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(status) {
            opened?.resume()
            opened = nil
        } else {
            failureStatus = status // keep reading: the body says what went wrong
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failureStatus == nil else {
            failureBody.append(data)
            return
        }
        for message in parser.feed(data) {
            guard let element = try? JSONDecoder().decode(Element.self, from: Data(message.data.utf8)) else { continue }
            events?.yield(element)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let failure: Error? = failureStatus.map { ALifeServerClient.serverError(status: $0, body: failureBody) } ?? error
        if let opened {
            // Never got a 2xx, so the caller is still waiting in `open`.
            opened.resume(throwing: failure ?? URLError(.badServerResponse))
            self.opened = nil
        } else {
            events?.finish(throwing: failure)
        }
        events = nil
        session.finishTasksAndInvalidate() // the session holds its delegate until then
    }
}

/// What a server says about itself at `GET /health`, which it says to anyone.
public struct ServerHealth: Decodable, Equatable, Sendable {
    public let status: String?
    /// Whether the server wants a token, which it always does now. `nil`
    /// from servers from before they had one, which want none.
    public let tokenRequired: Bool?

    enum CodingKeys: String, CodingKey {
        case status
        case tokenRequired = "token_required"
    }
}

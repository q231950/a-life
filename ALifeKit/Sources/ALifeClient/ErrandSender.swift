import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Why a task wasn't sent, with what to say about it.
public enum ErrandFailure: Error, Equatable, LocalizedError, Sendable {
    /// The server didn't answer: it is away, or Tailscale is off.
    case unreachable
    /// No server address is set.
    case noServer
    /// The character has left the lot.
    case notOnTheLot(String)
    /// The character waits for an answer to a request, and takes nothing
    /// until it gets one.
    case waitingForYou(String)
    /// This file is over 15 MB.
    case tooBig(String)
    /// The server wants a device token, and there is none or it is wrong.
    case needsToken
    /// The server refused, for this reason.
    case server(String)

    public var errorDescription: String? {
        switch self {
        case .unreachable: return "Couldn't reach your a*life server. Is Tailscale on?"
        case .noServer: return "Set up your server in a*life first."
        case .notOnTheLot(let name): return "\(name) isn't on the lot any more."
        case .waitingForYou(let name): return "\(name) is waiting for you to answer a request first. Open a*life?"
        case .tooBig(let filename): return "“\(filename)” is too big: files can be \(Upload.describe(size: Upload.maxSize)) at most."
        case .needsToken: return "Your a*life server needs this device's token. Open a*life and put it in Settings."
        case .server(let reason): return reason
        }
    }
}

extension ErrandFailure {
    /// What to say about `error`, which came from talking to the server about
    /// the character `agentName` (or, when uploading, about the file
    /// `filename`): a server that wants its token, a character that has left
    /// or waits for you, a file that is too big, or one that can't be reached.
    public init(_ error: Error, agentName: String, filename: String? = nil) {
        if let failure = error as? ErrandFailure {
            self = failure
        } else if let error = error as? ALifeClientError, case .server(let status, let reason) = error {
            switch status {
            case 401: self = .needsToken
            case 404: self = .notOnTheLot(agentName)
            case 409: self = .waitingForYou(agentName)
            case 413: self = .tooBig(filename ?? "That file")
            default: self = .server(reason)
            }
        } else if error is URLError {
            self = .unreachable
        } else {
            self = .server(error.localizedDescription)
        }
    }
}

/// The whole of sending a task to a character without opening the app:
/// uploads the files, then sends the message, and says what was sent. It
/// is what the App Intents, and later the share extension, do. Nothing is
/// sent if a file can't be uploaded.
public struct ErrandSender: Sendable {
    private let serverURL: any ServerURLStoring
    private let tokens: any AccessTokenStoring
    private let urlSession: URLSession
    private let now: @Sendable () -> Date
    private let makeID: @Sendable () -> String

    /// A session that gives up on a server that doesn't answer after ten
    /// seconds, rather than hanging until Siri gives up. Uploads say how
    /// long they need themselves.
    public static let quickSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 10
        return URLSession(configuration: configuration)
    }()

    public init(
        serverURL: any ServerURLStoring,
        tokens: any AccessTokenStoring = InMemoryAccessTokenStore(),
        urlSession: URLSession = ErrandSender.quickSession,
        now: @escaping @Sendable () -> Date = { Date() },
        makeID: @escaping @Sendable () -> String = { UUID().uuidString }
    ) {
        self.serverURL = serverURL
        self.tokens = tokens
        self.urlSession = urlSession
        self.now = now
        self.makeID = makeID
    }

    /// Hands `task`, with `files`, to `agent`, with an id of its own, so that
    /// sending it again never says it twice. By default it says it came
    /// through Siri, as everything an intent sends does; something you typed
    /// yourself, such as a reply to a notification, goes with no `via`, as
    /// one from the app's own message field does.
    public func send(
        task: String, files: [PendingAttachment] = [], via: MessageOrigin? = .siri, to agent: LotAgent
    ) async throws -> Errand {
        let task = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !task.isEmpty || !files.isEmpty else { throw ErrandFailure.server("There's no task to send.") }
        if let tooBig = files.first(where: \.isTooBig) { throw ErrandFailure.tooBig(tooBig.filename) }
        guard let url = serverURL.load() else { throw ErrandFailure.noServer }
        let client = ALifeServerClient(baseURL: url, token: tokens.load(for: url), urlSession: urlSession)

        var uploads: [String] = []
        for file in files {
            do {
                uploads.append(try await client.upload(file.data, filename: file.filename, contentType: file.contentType, to: agent.id).id)
            } catch {
                throw Self.failure(error, agent: agent, filename: file.filename)
            }
        }

        let id = makeID()
        let sent: SentMessage?
        do {
            sent = try await client.sendMessage(task, attachments: uploads, id: id, via: via, to: agent.id)
        } catch {
            throw Self.failure(error, agent: agent, filename: nil)
        }
        var errand = Errand(sessionID: agent.id, task: task, agentName: agent.name, agentColor: agent.color, sentAt: now())
        if let messageID = sent?.messageID {
            errand.messageID = messageID
            errand.conversationID = sent?.conversationID
        } else if !task.isEmpty, let found = await find(task, in: agent.id, with: client) {
            // An older server says nothing: it is the last one of yours with
            // these words.
            errand.messageID = found.message
            errand.conversationID = found.conversation
        } else {
            errand.conversationID = sent?.conversationID
        }
        return errand
    }

    /// The last message of yours with `task` in a session's conversation.
    private func find(_ task: String, in sessionID: String, with client: ALifeServerClient) async -> (message: String, conversation: String?)? {
        guard let state = try? await client.state(of: sessionID),
              let message = state.messages.last(where: { $0.kind == .user && $0.speaker == Message.you && $0.text == task })
        else { return nil }
        return (message.id, state.conversationID)
    }

    private static func failure(_ error: Error, agent: LotAgent, filename: String?) -> ErrandFailure {
        ErrandFailure(error, agentName: agent.name, filename: filename)
    }
}

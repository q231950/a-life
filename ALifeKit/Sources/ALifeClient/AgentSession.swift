import Foundation
import Observation

/// One character's session, as a front end sees it: what the character is
/// doing, the conversation with it, and its tool calls waiting for a yes or
/// no. Talk to it with `send(_:)`.
///
/// A `ServerConnection` makes these, one per session on the server, and keeps
/// them up to date.
@MainActor
@Observable
public final class AgentSession: SetsIfChanged {
    /// The session's id, which is also its character's, such as `builder`.
    public let id: String
    /// The session as the server last said, brought up to date by its
    /// events. Each part a view shows is copied out of it into an observed
    /// value of its own, below, and only when it changes, so a view is only
    /// drawn again when what it reads has changed: reading `state` itself
    /// doesn't follow it.
    @ObservationIgnored public private(set) var state: SessionState
    /// The most recent thing that went wrong when talking to this session.
    public private(set) var lastError: String?

    public private(set) var name: String
    /// The character's colour, as `#RRGGBB`, or `nil` if the server leaves
    /// it to the front end.
    public private(set) var color: String?
    /// Whether the character is working.
    public private(set) var status: RunStatus
    public private(set) var stopReason: StopReason?
    /// When the character carries on by itself, if it stopped on the 5-hour
    /// usage limit and is waiting for it to reset.
    public private(set) var resumesAt: Date?
    /// What the character is doing right now, such as the name of a tool.
    public private(set) var activity: String?
    /// What was said, by you and the character.
    public private(set) var transcript: [Message]
    /// The whole conversation in order: what was said, the tools the
    /// character used, and the tool calls that asked for a yes or no, with
    /// how each was settled.
    public private(set) var conversation: [ConversationEntry]
    /// The tool calls waiting for your yes or no right now.
    public private(set) var pendingApprovals: [Approval]
    /// The helpers out working for the character right now. Each one leaves
    /// the list once it has reported back.
    public private(set) var subagents: [Subagent]
    /// A tool call is waiting for your yes or no. Until it has one, the
    /// character can't be told anything else. Never with auto approve on:
    /// the server says yes for you, straight after the call asks, so it
    /// would only flash up for the moment in between.
    public private(set) var isWaitingForYou: Bool
    /// Whether the character has a job under way: running, stopped to ask
    /// you something, or paused by the usage limit. See
    /// `Cast.hasJobUnderWay(_:)`.
    public private(set) var hasJobUnderWay: Bool
    /// Whether the character stopped on Claude's 5-hour usage limit in the
    /// middle of a job, and carries on by itself once it resets. It goes by
    /// the stop reason, so it counts even when `resumesAt` is missing.
    public private(set) var isPausedByUsageLimit: Bool
    /// Whether the character's tool calls are allowed without asking you.
    /// Only this session's: each character has its own.
    public private(set) var autoApprove: Bool
    /// How full the character's Claude Code session is, and the model
    /// playing it, or `nil` if its session hasn't started.
    public private(set) var context: SessionContext?
    /// The model the character runs on, by its simple name, or `nil` for
    /// Claude Code's own default.
    public private(set) var model: ClaudeModel?
    /// The model the agents file gives the character, which the picker can
    /// go back to.
    public private(set) var fileModel: ClaudeModel?
    /// The avatar the character wears, by its id, or `nil` for none. Look
    /// it up with `ServerConnection.avatar(_:)`: an id that isn't among the
    /// avatars the server sent is as good as none.
    public private(set) var avatar: String?
    /// The avatar the agents file gives the character, which the picker can
    /// go back to.
    public private(set) var fileAvatar: String?
    /// The helpers the character has sent off in this conversation, out and
    /// back, with what each was sent to do.
    public let helpers: HelperRoster

    /// The model to show for the character, with its version: the one its
    /// session runs on, as Claude Code last said ("Opus 5.5"), or, before
    /// it has said, the one it will run on, as `options` describe it.
    public func modelName(among options: [ModelOption]) -> String {
        if let name = context?.modelName(among: options) { return name }
        guard let model else { return "Default model" }
        return options.first { $0.model == model }?.displayName ?? model.name
    }

    /// What was said in the session since this front end caught up with it,
    /// oldest first, as it happened: not what was said before, which comes
    /// with the snapshot it takes on when it connects, nor what the
    /// character said while finishing a job it already had when this front
    /// end first met it. The most recent few only. These are the lines
    /// worth saying out loud.
    public private(set) var newMessages: [Message] = []
    /// Whether the character is still on a job it already had when this
    /// front end first met it. What it does meanwhile happened while you
    /// were away: it goes to the log, not to `newMessages`. It ends once the
    /// character is seen without a job, or once you answer it or tell it
    /// something.
    public private(set) var isCatchingUp = true
    /// What the character said in the job it finished while you were away,
    /// oldest first: its replies since it was last told something, if
    /// catching up ended with its job done or with it waiting for you. The
    /// narrator turns it into a missed call. Empty otherwise, and once you
    /// answer it or tell it something.
    public private(set) var finishedWhileAway: [Message] = []

    /// Set by the connection while it has a server to talk to.
    @ObservationIgnored var client: ALifeServerClient?
    /// The connection the session is in, told whenever the session changes
    /// so it can keep its `Cast` up to date. Set by the connection.
    @ObservationIgnored weak var connection: ServerConnection?
    /// Where what the character does is written down. Set by the connection.
    @ObservationIgnored weak var log: EventLog?
    /// The sequence number the server had got to in the snapshot the
    /// connection last took on. Events up to it are in the snapshot
    /// already: they are only written down in the log, not applied again.
    @ObservationIgnored private(set) var caughtUpAt = 0
    /// Where to follow the session's events from: what this front end had
    /// seen of it before it took on the last snapshot. The server sends what
    /// happened since, which is written down in the log, then goes live.
    @ObservationIgnored private(set) var followsFrom: (conversationID: String?, after: Int) = (nil, 0)
    /// The session as this front end had seen it, brought up to date by the
    /// events the server sends again up to the snapshot, so the log can say
    /// what each one changed. `nil` once they are all in.
    @ObservationIgnored private var history: SessionState?
    /// How many of `newMessages` are kept.
    static let newMessagesKept = 20

    public init(_ state: SessionState) {
        id = state.id
        self.state = state
        name = state.name
        color = state.color
        status = state.status
        stopReason = state.stopReason
        resumesAt = Self.resumption(in: state)
        activity = state.activity
        transcript = state.messages
        conversation = state.conversation
        pendingApprovals = state.approvals
        subagents = state.subagents
        isWaitingForYou = Self.asksYou(in: state)
        hasJobUnderWay = Cast.hasJobUnderWay(state)
        isPausedByUsageLimit = Self.isPaused(in: state)
        autoApprove = state.autoApprove
        context = state.context
        model = state.model
        fileModel = state.fileModel
        avatar = state.avatar
        fileAvatar = state.fileAvatar
        helpers = HelperRoster()
        helpers.rebuild(from: state)
    }

    // MARK: Talking to the character

    /// Says something to the character, and hands it `attachments`, if any:
    /// each is uploaded first, then the message goes with them. Works while
    /// it is busy, too: it answers at its next step.
    ///
    /// If a file is too big, or can't be uploaded, nothing is sent, and
    /// `lastError` says which file and why. Returns whether it was sent, so
    /// the draft and the attachments can stay if it wasn't.
    /// `id` and `via` are as for `ALifeServerClient.sendMessage`.
    @discardableResult
    public func send(
        _ text: String, attachments: [PendingAttachment] = [], id messageID: String? = nil, via: MessageOrigin? = nil
    ) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty else { return false }
        if let tooBig = attachments.first(where: { Upload.isTooBig($0.data.count) }) {
            setIfChanged(\.lastError, Upload.tooBig(tooBig.filename, size: tooBig.data.count))
            return false
        }
        backWithIt()
        guard let client else {
            setIfChanged(\.lastError, "Not connected to a server.")
            return false
        }
        var ids: [String] = []
        for attachment in attachments {
            do {
                let upload = try await client.upload(attachment.data, filename: attachment.filename, contentType: attachment.contentType, to: id)
                ids.append(upload.id)
            } catch {
                setIfChanged(\.lastError, "Couldn't hand over “\(attachment.filename)”: \(error.localizedDescription)")
                return false
            }
        }
        await perform { _ = try await $0.sendMessage(text, attachments: ids, id: messageID, via: via, to: self.id) }
        return lastError == nil
    }

    /// Says that the file you picked, `filename`, of `size` bytes, is too
    /// big to hand over, before it is even read.
    public func refuse(_ filename: String, size: Int) {
        setIfChanged(\.lastError, Upload.tooBig(filename, size: size))
    }

    /// Says that the file you picked, `filename`, couldn't be read, and why.
    public func couldNotRead(_ filename: String, because error: Error) {
        setIfChanged(\.lastError, "Couldn't read “\(filename)”: \(error.localizedDescription)")
    }

    /// Where a file handed over in this conversation is, or `nil` while
    /// there's no server. A server that wants its access token refuses a
    /// fetch from this address alone: use `contents(of:)`.
    public func url(of upload: Upload) -> URL? {
        client?.uploadURL(upload.id, in: id)
    }

    /// A file handed over in this conversation, fetched from the server.
    /// Throws once the conversation has been started over, or with no
    /// server.
    public func contents(of upload: Upload) async throws -> Data {
        guard let client else { throw ALifeClientError.server(status: 0, reason: "Not connected to a server.") }
        return try await client.uploadedFile(upload.id, in: id)
    }

    /// How the character is set up, as the server runs it, fetched when
    /// asked. Throws with no server, or from one that doesn't offer it.
    public func configuration() async throws -> AgentConfiguration {
        guard let client else { throw ALifeClientError.server(status: 0, reason: "Not connected to a server.") }
        return try await client.configuration(of: id)
    }

    /// Stops whatever the character is doing.
    public func interrupt() async {
        await perform { try await $0.interrupt(self.id) }
    }

    /// Answers a tool call that is waiting for approval.
    public func respond(to approval: Approval, allow: Bool) async {
        backWithIt()
        await perform { try await $0.decide(approvalID: approval.id, allow: allow, in: self.id) }
    }

    /// Turns auto approve on or off for this character, for every front end.
    /// Turning it on also allows whatever is waiting for you. The switch
    /// shows the change straight away, and goes back if the server says no.
    public func setAutoApprove(_ enabled: Bool) async {
        let was = state.autoApprove
        state.autoApprove = enabled
        stateChanged()
        await perform { try await $0.setAutoApprove(enabled, in: self.id) }
        if lastError != nil, state.autoApprove == enabled {
            state.autoApprove = was
            stateChanged()
        }
    }

    /// Changes the model the character runs on, for every front end: at
    /// once if it is working, or else from its next start. `nil` goes back
    /// to the agents file's. The picker shows the change straight away, and
    /// goes back if the server says no.
    public func setModel(_ model: ClaudeModel?) async {
        let was = state.model
        state.model = model ?? state.fileModel
        stateChanged()
        await perform { try await $0.setModel(model, in: self.id) }
        if lastError != nil {
            state.model = was
            stateChanged()
        }
    }

    /// Changes the avatar the character wears, for every front end, by its
    /// id. `nil` goes back to the agents file's. The picker shows the change
    /// straight away, and goes back if the server says no.
    public func setAvatar(_ avatar: String?) async {
        let was = state.avatar
        state.avatar = avatar ?? state.fileAvatar
        stateChanged()
        await perform { try await $0.setAvatar(avatar, in: self.id) }
        if lastError != nil {
            state.avatar = was
            stateChanged()
        }
    }

    /// Ends the conversation and starts an empty one, for every front end.
    public func startOver() async {
        await perform { try await $0.startOver(self.id) }
    }

    private func perform(_ call: (ALifeServerClient) async throws -> Void) async {
        guard let client else {
            setIfChanged(\.lastError, "Not connected to a server.")
            return
        }
        do {
            try await call(client)
            setIfChanged(\.lastError, nil)
        } catch {
            setIfChanged(\.lastError, error.localizedDescription)
        }
    }

    /// You're back with the character, answering it or telling it
    /// something: whatever it did while you were away is behind you.
    private func backWithIt() {
        setIfChanged(\.isCatchingUp, false)
        setIfChanged(\.finishedWhileAway, [])
    }

    // MARK: Kept up to date by the connection

    /// Takes in one of the session's events. One the last snapshot has
    /// already is only written down in the log, as while you were away;
    /// a later one happens now.
    func apply(_ envelope: EventEnvelope) {
        guard envelope.seq > caughtUpAt else {
            if var history {
                let before = history
                history.apply(envelope)
                record(envelope, from: before, to: history, isWhileAway: true)
                self.history = envelope.seq < caughtUpAt ? history : nil
            }
            return
        }
        history = nil
        let before = state
        let isWhileAway = isCatchingUp
        state.apply(envelope)
        helpers.take(envelope, in: state)
        stateChanged()
        if !isWhileAway, case .message(let message) = envelope.event, state.messages.count > before.messages.count {
            newMessages.append(message)
            if newMessages.count > Self.newMessagesKept {
                newMessages.removeFirst(newMessages.count - Self.newMessagesKept)
            }
        }
        record(envelope, from: before, to: state, isWhileAway: isWhileAway)
        finishCatchingUp()
    }

    /// Takes on the session as the server has it now, all at once, rather
    /// than event by event, so a front end that launches or reconnects
    /// shows where things stand without going through everything that
    /// happened meanwhile. What did happen meanwhile still comes, from
    /// `followsFrom`, for the log.
    func catchUp(to snapshot: SessionState) {
        // From what the log had got to, if the connection dropped before
        // what was missed last time had all come in.
        let seen = history ?? state
        followsFrom = (seen.conversationID, seen.lastSeq)
        history = seen
        if state != snapshot {
            state = snapshot
            helpers.rebuild(from: state)
            stateChanged()
        }
        caughtUpAt = snapshot.lastSeq
        finishCatchingUp()
    }

    /// Catching up is over once the character isn't working any more:
    /// whatever job it had before you came is done, or it is waiting for
    /// you. If it finished a job, or is waiting for you, what it said
    /// meanwhile is kept for a missed call.
    private func finishCatchingUp() {
        guard isCatchingUp, state.status != .running else { return }
        isCatchingUp = false
        guard (state.status == .idle && state.stopReason == .endTurn) || isWaitingForYou else { return }
        let sinceToldSomething = state.messages.reversed().prefix { $0.kind != .user }.reversed()
        setIfChanged(\.finishedWhileAway, Array(sinceToldSomething.filter { $0.kind == .agent }.suffix(Self.newMessagesKept)))
    }

    /// Copies what changed in `state` into the values views read, each only
    /// if it is different, and tells the connection.
    private func stateChanged() {
        setIfChanged(\.name, state.name)
        setIfChanged(\.color, state.color)
        setIfChanged(\.status, state.status)
        setIfChanged(\.stopReason, state.stopReason)
        setIfChanged(\.resumesAt, Self.resumption(in: state))
        setIfChanged(\.activity, state.activity)
        setIfChanged(\.transcript, state.messages)
        setIfChanged(\.conversation, state.conversation)
        setIfChanged(\.pendingApprovals, state.approvals)
        setIfChanged(\.subagents, state.subagents)
        setIfChanged(\.isWaitingForYou, Self.asksYou(in: state))
        setIfChanged(\.hasJobUnderWay, Cast.hasJobUnderWay(state))
        setIfChanged(\.isPausedByUsageLimit, Self.isPaused(in: state))
        setIfChanged(\.autoApprove, state.autoApprove)
        setIfChanged(\.context, state.context)
        setIfChanged(\.model, state.model)
        setIfChanged(\.fileModel, state.fileModel)
        setIfChanged(\.avatar, state.avatar)
        setIfChanged(\.fileAvatar, state.fileAvatar)
        connection?.sessionsChanged()
    }

    private static func resumption(in state: SessionState) -> Date? {
        state.stopReason == .usageLimit ? state.resumesAt : nil
    }

    private static func asksYou(in state: SessionState) -> Bool {
        !state.autoApprove && !state.approvals.isEmpty
    }

    private static func isPaused(in state: SessionState) -> Bool {
        state.status != .terminated && state.stopReason == .usageLimit
    }

    /// Writes down in the log what `envelope` changed, if it is worth
    /// looking back on: `before` is the session as it was before, and
    /// `state` as it is after.
    private func record(_ envelope: EventEnvelope, from before: SessionState, to state: SessionState, isWhileAway: Bool) {
        guard let log else { return }
        let entry: (EventLog.Entry.Kind, String)?
        switch envelope.event {
        case .message(let message) where state.messages.count > before.messages.count:
            switch message.kind {
            case .agent: entry = (.reply, message.text)
            case .error: entry = (.error, message.text)
            case .user where message.speaker == Message.aLife: entry = (.continued, "Told to carry on: \(message.text)")
            case .user: entry = nil
            }
        case .subagentStarted(let subagent) where state.subagents.count > before.subagents.count:
            entry = (.helperSent, "Sent a helper off: \(subagent.task)")
        case .subagentFinished(let subagentID):
            entry = before.subagents.first { $0.id == subagentID }.map { (.helperBack, "A helper reported back: \($0.task)") }
        case .statusChanged(let status, let stopReason, let resumesAt)
            where status != before.status || stopReason != before.stopReason || resumesAt != before.resumesAt:
            switch (status, stopReason) {
            case (.idle, .endTurn): entry = (.jobDone, "Finished the job")
            case (.idle, .interrupted): entry = (.stopped, "Was stopped")
            case (.idle, .usageLimit):
                let back = resumesAt.map { " Back at \($0.formatted(date: .omitted, time: .shortened))." } ?? ""
                entry = (.usageLimit, "Hit the 5-hour usage limit.\(back)")
            default: entry = nil
            }
        case .approvalRequested(let approval) where !before.autoApprove && state.approvals.count > before.approvals.count:
            // With auto approve on, it goes ahead without asking you.
            entry = (.waitingForYou, "Asked to use \(approval.toolName): \(approval.input)")
        default:
            entry = nil
        }
        guard let (kind, text) = entry else { return }
        log.record(kind, text, sessionID: id, name: state.name, time: envelope.time ?? Date(), isWhileAway: isWhileAway)
    }
}

// MARK: For previews and tests

extension AgentSession {
    /// Takes in `event` as the next one the server sends, at `time`, with no
    /// server and no network. For `ALifeFakes`, whose previews show helpers
    /// that went out a while ago.
    @_spi(Fakes)
    public func takeIn(_ event: SessionEvent, at time: Date?) {
        apply(EventEnvelope(seq: state.lastSeq + 1, event: event, time: time))
    }
}

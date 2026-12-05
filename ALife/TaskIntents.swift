import ALifeClient
import AppIntents
import Foundation

/// "How's the Builder getting on in a*life?", "Check on my task": says how
/// a task is getting on, reading it from the server as it is now, and for one
/// that has finished, the first sentences of the character's reply. It checks
/// on the task named, or else your latest with the character named, or else
/// your latest at all, and returns it, so a shortcut can carry on with it.
struct CheckOnTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Check on a Task"
    static let description = IntentDescription("Says how a task you sent to one of your a*life characters is getting on.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Agent")
    var agent: AgentEntity?

    @Parameter(title: "Task")
    var errand: ErrandEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Check on \(\.$errand) from \(\.$agent)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<ErrandEntity> & ProvidesDialog & ShowsSnippetIntent {
        let sent = try Self.errand(errand?.id, agent: agent)
        let (progress, _) = try await IntentServices.progress(of: sent)
        var said = progress.sentence(agent: sent.agentName, task: sent.title, time: IntentServices.time)
        if case .finished(let reply?) = progress {
            said += " It said: " + ErrandProgress.firstSentences(of: reply)
        }
        return .result(
            value: ErrandEntity(sent, progress: progress),
            dialog: IntentDialog(stringLiteral: said),
            snippetIntent: TaskStatusSnippet(sent)
        )
    }

    /// The task to check on: the one with this id, or your latest with `agent`,
    /// or your latest at all.
    static func errand(_ id: String?, agent: AgentEntity?) throws -> Errand {
        let recent = IntentServices.errands.recent()
        if let id, let found = recent.first(where: { $0.id == id }) { return found }
        if let agent {
            guard let latest = recent.first(where: { $0.sessionID == agent.id }) else {
                throw IntentFailure("You haven't sent \(agent.name) on a task from this device lately.")
            }
            return latest
        }
        guard let latest = recent.first else {
            throw IntentFailure("You haven't sent anyone on a task from this device lately.")
        }
        return latest
    }
}

/// Waits for a task to finish and gives back the character's reply as text,
/// for Shortcuts to hand on, to the Use Model action, say. Intents can't run
/// for ever, so it gives up after a while and says how far it had got.
struct WaitForTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Wait for a Task"
    static let description = IntentDescription("Waits for a task you sent to one of your a*life characters to finish, and gives back its reply.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .background

    /// How long it follows the task for before it gives up.
    static let patience = Duration.seconds(120)

    @Parameter(title: "Task")
    var errand: ErrandEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Wait for \(\.$errand)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let sent = try CheckOnTaskIntent.errand(errand.id, agent: nil)
        let client = try IntentServices.client()
        let first: SessionState
        do {
            first = try await client.state(of: sent.sessionID)
        } catch {
            throw IntentFailure(ErrandFailure(error, agentName: sent.agentName))
        }
        let progress = await Self.follow(sent, from: first, with: client, for: Self.patience)
        let said = progress.sentence(agent: sent.agentName, task: sent.title, time: IntentServices.time)
        switch progress {
        case .finished(let reply?):
            return .result(value: reply, dialog: IntentDialog(stringLiteral: said + " It said: " + ErrandProgress.firstSentences(of: reply)))
        case .failed(let reason):
            return .result(value: reason ?? "", dialog: IntentDialog(stringLiteral: said))
        default:
            // Over without a word, or still going: how far it got.
            return .result(value: "", dialog: IntentDialog(stringLiteral: progress.isOver ? said : said + " It is taking a while, so I stopped waiting."))
        }
    }

    /// Follows `errand` in its session's events from `state` until it is over
    /// or `patience` has passed, and says how it was getting on.
    static func follow(_ errand: Errand, from state: SessionState, with client: ALifeServerClient, for patience: Duration) async -> ErrandProgress {
        let latest = Latest(state)
        guard !ErrandProgress.of(errand, in: state).isOver else { return ErrandProgress.of(errand, in: state) }
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                guard let events = try? await client.events(of: errand.sessionID, conversationID: state.conversationID, after: state.lastSeq) else { return }
                do {
                    for try await envelope in events {
                        if latest.apply(envelope, to: errand).isOver { return }
                    }
                } catch {}
            }
            group.addTask { try? await Task.sleep(for: patience) }
            _ = await group.next()
            group.cancelAll()
        }
        return ErrandProgress.of(errand, in: latest.state)
    }

    /// The session as the events leave it, shared by the two tasks that race.
    private final class Latest: @unchecked Sendable {
        private let lock = NSLock()
        private var current: SessionState

        init(_ state: SessionState) { current = state }

        var state: SessionState { lock.withLock { current } }

        func apply(_ envelope: EventEnvelope, to errand: Errand) -> ErrandProgress {
            lock.withLock {
                current.apply(envelope)
                return ErrandProgress.of(errand, in: current)
            }
        }
    }
}

/// "Who's on the lot in a*life?": each character and what it is doing, as a
/// card and a sentence, and the characters themselves for a shortcut to use.
struct ListAgentsIntent: AppIntent {
    static let title: LocalizedStringResource = "Who's on the Lot"
    static let description = IntentDescription("Lists the characters on your a*life lot and what each is doing.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .background

    func perform() async throws -> some IntentResult & ReturnsValue<[AgentEntity]> & ProvidesDialog & ShowsSnippetIntent {
        let listing = await IntentServices.roster()
        guard !listing.agents.isEmpty else {
            throw IntentFailure(listing.source == .none ? ErrandFailure.unreachable : ErrandFailure.server("There's no one on the lot."))
        }
        var said = listing.agents.map { "\($0.name) is \($0.status.prefix(1).lowercased() + $0.status.dropFirst())" }.joined(separator: ". ") + "."
        if let asOf = listing.asOf { said = "As of \(IntentServices.time(asOf)), when I last reached your server. " + said }
        return .result(
            value: listing.agents.map { AgentEntity($0, asOf: listing.asOf) },
            dialog: IntentDialog(stringLiteral: said),
            snippetIntent: LotSnippet()
        )
    }
}

/// "Stop the Builder": interrupts whatever the character is doing, after
/// asking, since that is whatever it is doing, not only one task.
struct StopAgentIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop an Agent"
    static let description = IntentDescription("Stops whatever one of your a*life characters is doing.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Agent", requestValueDialog: "Who should stop?")
    var agent: AgentEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Stop \(\.$agent)")
    }

    init() {}

    init(agent: AgentEntity) {
        self.agent = agent
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await requestConfirmation(
            actionName: .custom(
                acceptLabel: "Stop", acceptAlternatives: [],
                denyLabel: "Keep going", denyAlternatives: [],
                destructive: true
            ),
            dialog: IntentDialog(stringLiteral: "Stop \(agent.name)? It will drop whatever it is doing, not only your task.")
        )
        do {
            try await IntentServices.client().interrupt(agent.id)
        } catch let failure as IntentFailure {
            throw failure
        } catch {
            throw IntentFailure(ErrandFailure(error, agentName: agent.name))
        }
        return .result(dialog: IntentDialog(stringLiteral: "Stopped \(agent.name)."))
    }
}

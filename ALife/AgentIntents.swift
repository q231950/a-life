import ALifeClient
import AppIntents
import UniformTypeIdentifiers

/// "Send an agent on a task in a*life", "Give the Builder a task", "Ask the
/// Builder in a*life": hands a task to one of the characters on the lot,
/// without opening it.
///
/// There is no confirmation step: the only questions Siri asks are the ones
/// it needs answered, who and what, and then the task goes. Saying the
/// character and the task already is the confirmation. Like every intent
/// here, it only runs on a device that is unlocked, since a character can
/// run commands and the device holds the server's token.
struct SendAgentOnTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Send an Agent on a Task"
    static let description = IntentDescription("Hands a task to one of the characters on your a*life lot.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Agent", requestValueDialog: "Who should do it?")
    var agent: AgentEntity?

    @Parameter(title: "Task", inputOptions: String.IntentInputOptions(multiline: true), requestValueDialog: "What should they do?")
    var task: String?

    @Parameter(title: "Files", supportedContentTypes: [.item])
    var files: [IntentFile]?

    static var parameterSummary: some ParameterSummary {
        Summary("Send \(\.$agent) to \(\.$task)") {
            \.$files
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<ErrandEntity> & ProvidesDialog & ShowsSnippetIntent {
        // Who: the one named, or whoever is picked from the lot.
        let chosen: AgentEntity
        if let agent {
            chosen = agent
        } else {
            let listing = await IntentServices.roster()
            guard !listing.agents.isEmpty else {
                throw IntentFailure(listing.source == .none ? ErrandFailure.unreachable : ErrandFailure.server("There's no one on the lot."))
            }
            chosen = try await $agent.requestValue("Who should do it?")
        }

        // What: in the character's name, if it wasn't said.
        let text: String
        if let task, !task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text = task
        } else {
            text = try await $task.requestValue("What should \(chosen.name) do?")
        }

        // The character as it is now: it may have left since a shortcut was saved.
        guard let lookup = await IntentServices.directory.agent(withID: chosen.id), lookup.isOnTheLot else {
            throw IntentFailure(ErrandFailure.notOnTheLot(chosen.name))
        }

        // Its summary is made while the task goes, so it adds nothing to the wait.
        async let suggested = OnDeviceModel.summarise(text)
        var errand: Errand
        do {
            errand = try await IntentServices.sender.send(task: text, files: (files ?? []).map(Self.attachment), to: lookup.agent)
        } catch {
            throw IntentFailure(error)
        }
        let summary = TaskSummary.make(task: text, agentName: lookup.agent.name, suggested: await suggested)
        errand.summary = summary
        IntentServices.errands.add(errand)

        let card = SentTaskSnippet(agentID: errand.sessionID, agentName: errand.agentName, agentColor: errand.agentColor, summary: summary)
        return .result(
            value: ErrandEntity(errand),
            dialog: "Sent \(errand.agentName): \(Self.spoken(summary)).",
            snippetIntent: card
        )
    }

    /// A file handed to the intent, ready to be uploaded: what it is called,
    /// what kind of file it is and what is in it. Files over 15 MB are
    /// refused by the sender before anything goes.
    static func attachment(_ file: IntentFile) -> PendingAttachment {
        let type = file.type ?? UTType(filenameExtension: (file.filename as NSString).pathExtension)
        return PendingAttachment(
            filename: file.filename,
            contentType: type?.preferredMIMEType ?? "application/octet-stream",
            data: file.data
        )
    }

    /// The summary in the middle of a sentence: "build a cafe", not "Build
    /// a cafe", unless it starts with a name or an acronym.
    static func spoken(_ summary: String) -> String {
        let letters = Array(summary)
        guard letters.count > 1, letters[0].isUppercase, letters[1].isLowercase else { return summary }
        return letters[0].lowercased() + String(letters.dropFirst())
    }
}

/// Opens a character's conversation in the app: from "Open the Builder", a
/// card's Open button, Spotlight and Shortcuts.
struct OpenAgentIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open an Agent"
    static let description = IntentDescription("Opens a character's conversation in a*life.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Agent")
    var target: AgentEntity

    init() {}

    init(target: AgentEntity) {
        self.target = target
    }

    /// When the app handles it itself (`onAppIntentExecution` in `WorldView`,
    /// iOS only) this isn't called; otherwise it asks the router, as a tapped
    /// notification does.
    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.open(session: target.id)
        return .result()
    }
}

/// Talks to a character out loud in the app: from "Talk to the Builder in
/// a*life", the Action button and Shortcuts. It opens the app in Minimal,
/// picks the character and starts a voice conversation with it; with no
/// character given, it starts one hands-free, which asks who you'd like to
/// talk to. Not an `OpenIntent`, since the character may be left out.
struct TalkToAgentIntent: AppIntent {
    static let title: LocalizedStringResource = "Talk to an Agent"
    static let description = IntentDescription("Opens a*life and talks to a character out loud: you speak, and its replies are said back in its voice.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Agent")
    var agent: AgentEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Talk to \(\.$agent)")
    }

    init() {}

    init(agent: AgentEntity?) {
        self.agent = agent
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.talk(to: agent?.id)
        return .result()
    }
}

// TargetContentProvidingIntent, and with it `onAppIntentExecution`, is
// unavailable on macOS: there `perform()` does the opening.
#if !os(macOS)
extension OpenAgentIntent: TargetContentProvidingIntent {}
#endif

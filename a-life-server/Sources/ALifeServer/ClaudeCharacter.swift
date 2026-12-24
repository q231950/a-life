import ALifeAPI
import Foundation
import Vapor

/// A character played by a Claude Code session of its own.
///
/// The session is the `claude` CLI, driven the way the Agent SDK drives it:
/// what you say goes in on its stdin, and what it does comes out of its
/// stdout as stream-json, which this turns into the session's events.
///
/// - Its replies become messages, everything it says along the way as well
///   as its answer at the end.
/// - Each tool it uses is a tool use in the conversation, so you can follow
///   along. Its helpers' tools aren't: they're out working on their own.
/// - When it wants to use a tool that needs permission, the CLI asks over
///   the same pipe (`can_use_tool`), and that becomes an approval that waits
///   for a front end to answer.
/// - When it sends a subagent off (a call to the `Agent` tool), that is a
///   helper out, until the subagent reports back. Each character has one
///   subagent of its own, defined with `--agents`: see `Character.helper`.
/// - Files go both ways, kept in the conversation's folder in the
///   `UploadStore`, which the CLI is given with `--add-dir`. What you hand
///   it comes with what you say: a picture block for each picture Claude can
///   look at, and a line saying where each file is. What it saves in the
///   folder's `for-you` is handed to you after each tool's result and at the
///   end of each turn. It is told how in its system prompt, with its role.
/// - It has a home of its own (`AgentHome`), where it keeps its memories and
///   notes, and Claude Code keeps none of its own. It is told about the home
///   after its role, with the index of its memories, and its helper at the
///   end of its prompt. The home is one of the session's directories
///   (`--add-dir`), with settings that let it read and write there without
///   asking; should Claude Code ask all the same, it is let through without
///   asking you. A character in `plan` mode can only read it.
///
/// The CLI runs where the character works: on the lot, in the a*life
/// checkout for the Engineer, or in a project of its own
/// (`Character.workspace`). It starts with the
/// first message of a conversation and keeps running, so the character
/// remembers what was said. Starting over stops
/// it; the next message starts a fresh session. If the CLI stops on its own,
/// the next message resumes the same session.
///
/// A turn that ends on Claude's 5-hour usage limit isn't the end of the
/// job: the character waits for the limit to reset, and a minute after it
/// tells itself "please continue", as a*life, in the same session. Telling
/// it anything yourself, stopping it or starting it over calls that off.
/// Who is waiting is kept in `PendingContinues`, so it outlasts a restart.
/// The weekly limits are only reported.
///
/// What Claude Code says about the 5-hour window on every turn goes to the
/// `UsageHub`, for the front ends' gauge and the lot's day.
///
/// How full the character's context is, and the model playing it, are
/// emitted as `session.context`, for the front ends' context ring. Claude
/// Code is asked (`get_context_usage`) when it starts, after each turn and
/// after it compacts, for the point where it compacts by itself; between
/// answers, the tokens follow the usage on each of the character's own
/// replies. If it won't say, the ring measures against the window its
/// turns report instead.
///
/// The model it runs on is the agents file's, unless a front end's model
/// picker changes it: at once, with `set_model`, while its CLI runs, and
/// otherwise with `--model` when it next starts. What Claude Code then
/// says it runs on, a full id such as `claude-opus-5-5`, goes to the
/// context ring.
actor ClaudeCharacter: SessionBackend {
    /// What a*life says to a character once the usage limit has reset.
    static let pleaseContinue = "please continue"
    /// How long after the limit resets the character carries on, to be sure
    /// it has.
    static let afterReset: TimeInterval = 60
    /// How soon after the server starts a character carries on whose limit
    /// reset while the server wasn't running.
    static let afterStart: TimeInterval = 10

    private let character: Character
    private let hub: SessionHub
    private let claudeCode: any ClaudeCodeLauncher
    private let logger: Logger
    private let continues: PendingContinues
    private let clock: any WakeClock
    /// Where what Claude Code says about the 5-hour window goes.
    private let usage: UsageHub?
    /// Where a model chosen in a front end is kept across restarts.
    private let choices: ModelChoices?
    /// What Claude Code says about the models, learnt from its answer to
    /// `initialize`.
    private let models: ModelCatalog?

    /// The model the character runs on, or `nil` for Claude Code's own
    /// default.
    private var model: ClaudeModel?
    /// The `set_model` request out, and the model to go back to if Claude
    /// Code refuses it.
    private var modelSwitch: (id: String, was: ClaudeModel?)?
    /// The `initialize` request out, whose answer lists the models.
    private var initializeRequest: String?

    /// The CLI playing the character in this conversation, once started.
    private var connection: (any ClaudeCodeConnection)?
    /// The Claude Code session the conversation is in, once the CLI has
    /// said, so that it can be resumed.
    private var claudeSessionID: String?
    /// Whether the character is taking a turn: from what you say until the
    /// CLI reports the result.
    private var turnActive = false
    /// An interrupted turn still ends with a result, which mustn't end the
    /// next turn too. The interrupt already said the character stopped.
    private var swallowNextResult = false
    /// Tool calls waiting for a yes or no, by the CLI's request id, with the
    /// input to allow them with.
    private var approvals: [String: JSONValue] = [:]
    /// Helpers out, by the id of the tool call that sent them off.
    private var helpers: [String: HelperOut] = [:]
    private var activity: String?
    /// What the character last said in this turn, so the turn's result isn't
    /// repeated.
    private var lastReply: String?
    /// What Claude Code last said about the usage limits.
    private var rateLimit: UsageLimit.Info?
    /// Whether this turn ran into a usage limit, and what Claude Code said
    /// about it, held back until the turn ends in case the character waits
    /// it out rather than having it shown as an error.
    private var hitLimit = false
    private var limitNotice: String?
    /// Waits for the usage limit to reset, then carries on.
    private var waitingForLimit: Task<Void, Never>?
    /// How full the context is, as far as it is known.
    private var context = SessionContext()
    /// What was last said about it, so the same isn't said twice.
    private var contextSaid: SessionContext?
    /// The last call to the model whose tokens were counted in the session's
    /// `spentTokens`, by who made it: "" for the character, or the id of the
    /// tool call that sent a helper off. Its message's id, and its tokens.
    private var lastCalls: [String: (id: String?, tokens: Int)] = [:]
    /// The window the last turn reported, for when Claude Code won't say
    /// where it compacts.
    private var turnWindow: Int?
    /// The window Claude Code said auto-compact works within.
    private var compactionWindow: Int?
    /// The request asking Claude Code how full the context is, while it
    /// waits for the answer.
    private var contextQuestion: String?
    /// Whether to ask again once the answer comes.
    private var asksAboutContextAgain = false
    /// Whether this CLI refused to say, so it isn't asked again.
    private var contextRefused = false
    /// The tools Claude Code said the session has, once it has started.
    private var sessionTools: [String]?

    /// Where the files handed over in the character's conversations are
    /// kept, if anywhere.
    private let uploads: UploadStore?
    /// The folder of the conversation's files, which the CLI is given with
    /// `--add-dir`, once it has started with one.
    private var uploadsFolder: URL?
    /// What a*life has to tell the character with whatever it is told next,
    /// such as a file it saved for you that was too big to hand over.
    private var notesForNextTurn: [String] = []

    /// The character's home, where it keeps what it remembers, if it has one.
    private let home: AgentHome?

    private struct HelperOut {
        /// The kind of subagent, such as `construction-worker`.
        var agentType: String?
        /// Claude Code's id for its work, which its own requests carry.
        var taskID: String?
        /// Whether it works on after the call that sent it returns.
        var inBackground = false
    }

    init(
        _ character: Character,
        hub: SessionHub,
        claudeCode: any ClaudeCodeLauncher,
        logger: Logger,
        continues: PendingContinues = PendingContinues(file: nil),
        clock: any WakeClock = SystemWakeClock(),
        usage: UsageHub? = nil,
        model: ClaudeModel? = nil,
        choices: ModelChoices? = nil,
        models: ModelCatalog? = nil,
        uploads: UploadStore? = nil,
        home: AgentHome? = nil
    ) {
        self.character = character
        self.hub = hub
        self.claudeCode = claudeCode
        self.logger = logger
        self.continues = continues
        self.clock = clock
        self.usage = usage
        self.model = model
        self.choices = choices
        self.models = models
        self.uploads = uploads
        self.home = home
    }

    /// The CLI's arguments. The home's index is read as they are made, so
    /// the character is shown it as it is when its CLI starts.
    var arguments: [String] {
        let (homeSection, helperSection) = Self.homeSections(for: character, home: home)
        let agents: JSONValue = [character.helper.name: character.helper.definition(adding: helperSection)]
        var role = character.role
        if let homeSection {
            role += "\n\n" + homeSection
        }
        if let uploadsFolder {
            role += "\n\n" + Self.handingOver(in: uploadsFolder)
        }
        var arguments = [
            "--print",
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--verbose",
            // Permission requests come to this server, over stdio.
            "--permission-prompt-tool", "stdio",
            "--permission-mode", character.permissionMode,
            "--append-system-prompt", role,
            "--agents", String(decoding: (try? agents.encoded()) ?? Data("{}".utf8), as: UTF8.self),
        ]
        if let uploadsFolder {
            // So it reads what you hand it, and saves what it hands you, as
            // it would in its own workspace.
            arguments += ["--add-dir", uploadsFolder.path]
        }
        if let home {
            // So it and its helper read and write there as in its workspace.
            arguments += ["--add-dir", home.root.path]
        }
        arguments += ["--settings", Self.settings(for: home, canWrite: Self.writesHome(character))]
        if let model {
            arguments += ["--model", model.rawValue]
        }
        if let claudeSessionID {
            arguments += ["--resume", claudeSessionID]
        }
        return arguments
    }

    /// How the character is set up, as its CLI is started, with the tools
    /// its session has once it has said.
    func configuration(origin: Cast.Origin) -> AgentConfiguration {
        AgentConfiguration(character, origin: origin, arguments: arguments, tools: sessionTools)
    }

    // MARK: Its home

    /// Whether `character` can write in its home: not in `plan` mode, where
    /// Claude Code writes nothing, so it is only told it can read there.
    static func writesHome(_ character: Character) -> Bool {
        character.permissionMode != "plan"
    }

    /// Whether a helper with `tools` can write files with them.
    static func writesFiles(_ tools: [String]) -> Bool {
        tools.contains { homeWritingTools.contains($0) }
    }

    /// The tools that read a file, and those that write one, which are let
    /// through without asking you inside the character's home.
    static let homeReadingTools: Set<String> = ["Read"]
    static let homeWritingTools: Set<String> = ["Write", "Edit", "MultiEdit"]

    /// What `character` is told about its `home`, after its role, and what
    /// its helper is told, at the end of its prompt; neither without a home.
    static func homeSections(for character: Character, home: AgentHome?) -> (role: String?, helper: String?) {
        guard let home else { return (nil, nil) }
        let writes = writesHome(character)
        return (
            home.instructions(canWrite: writes),
            home.helperInstructions(canWrite: writes && writesFiles(character.helper.tools))
        )
    }

    /// The `--settings` the CLI starts with, as JSON: Claude Code's own
    /// memory off, and, with a `home`, rules that let the character and its
    /// helper read there, and write there if it `canWrite`, without asking.
    /// Only its own home: never the folder of homes, or anyone else's. A
    /// home reached through a link has a rule for where it really is, too.
    static func settings(for home: AgentHome?, canWrite: Bool) -> String {
        var settings: [String: JSONValue] = [
            // Belt and braces, with CLAUDE_CODE_DISABLE_AUTO_MEMORY.
            "autoMemoryEnabled": false,
        ]
        if let home {
            var folders = [home.root.path]
            if let resolved = AgentHome.resolved(home.root.path) {
                folders.append("/" + resolved.joined(separator: "/"))
            }
            var allowed: [JSONValue] = []
            for folder in folders where !allowed.contains(.string(rule("Read", folder))) {
                // Claude Code's rules for an absolute path start with `//`,
                // and `Edit` stands for every tool that writes a file.
                allowed.append(.string(rule("Read", folder)))
                if canWrite { allowed.append(.string(rule("Edit", folder))) }
            }
            settings["permissions"] = ["allow": .array(allowed)]
        }
        return String(decoding: (try? JSONValue.object(settings).encoded()) ?? Data("{}".utf8), as: UTF8.self)
    }

    /// Claude Code's permission rule for `tool` on everything in `folder`.
    private static func rule(_ tool: String, _ folder: String) -> String {
        var folder = folder
        while folder.count > 1, folder.hasSuffix("/") { folder.removeLast() }
        return "\(tool)(/\(folder)/**)"
    }

    /// Whether the tool call `request`, a `can_use_tool`, only reads or
    /// writes a file in the character's home, and so goes ahead without
    /// asking you. Writing only if it can write there.
    private func isInHome(_ request: JSONValue) -> Bool {
        guard let home, let tool = request["tool_name"]?.string,
              Self.homeReadingTools.contains(tool) || (Self.writesHome(character) && Self.homeWritingTools.contains(tool)),
              let path = request["input"]?["file_path"]?.string else { return false }
        return home.allowsWithoutAsking(path: path)
    }

    // MARK: Its files

    /// What the character is told about handing files over, with its
    /// conversation's folder for them, `folder`.
    static func handingOver(in folder: URL) -> String {
        let outbox = folder.appendingPathComponent(UploadStore.handBackFolderName, isDirectory: true).path
        return """
            # Files in this conversation
            The person you work for can hand you pictures, videos and other files. They're kept in \(folder.path), and each message they come with says where; you can read them there without asking.
            To hand a file to the person, save it in \(outbox); it shows up in the conversation, for them to open and save. It is taken from there as soon as the step that saved it is done, so save it finished, in one go, and save it again to hand over a new version. A file can be \(Upload.describe(size: Upload.maxSize)) at most. Files are kept only for as long as this conversation lasts.
            """
    }

    // MARK: SessionBackend

    func handleMessage(_ text: String, attachments: [UploadStore.Stored], id: String?, via: MessageOrigin?) async throws -> SentMessage {
        // Said already, such as when a send is tried again: nothing more.
        if let id, await hub.state.messages.contains(where: { $0.id == id }) {
            return SentMessage(messageID: id, conversationID: await hub.state.conversationID)
        }
        guard approvals.isEmpty else {
            throw Abort(.conflict, reason: "\(character.name) is waiting for an answer to its request")
        }
        await stopWaitingForLimit() // you've said what to do next
        let messageID = text.isEmpty ? nil : id ?? UUID().uuidString
        try await say(text, as: Message.you, attachments: attachments.map(\.upload), id: messageID, via: via)
        return SentMessage(messageID: messageID, conversationID: await hub.state.conversationID)
    }

    /// What the character is told with something that came through Siri,
    /// which is spoken and written down by a machine.
    static let misheardNote = "This came through Siri, spoken and transcribed, so a word may be misheard: go by what makes sense."

    /// Tells the character `text`, as `speaker`, with the files
    /// `attachments`, starting its CLI if needed.
    private func say(
        _ text: String, as speaker: String, attachments: [Upload] = [], id: String? = nil, via: MessageOrigin? = nil
    ) async throws {
        if connection == nil, let uploads {
            // Its folder for the files, for the CLI about to start.
            uploadsFolder = await uploads.folder(of: character.id)
        }
        let connection = try startIfNeeded()
        let startsTurn = !turnActive
        turnActive = true
        // Each file where it was handed over: straight before what was said.
        for upload in attachments {
            await hub.emit(.uploaded(upload))
        }
        if !text.isEmpty {
            await hub.emit(.message(Message(id: id ?? UUID().uuidString, kind: .user, speaker: speaker, text: text, via: via)))
        }
        if startsTurn {
            await hub.emit(.statusChanged(.running, stopReason: nil))
        }
        var notes = notesForNextTurn
        notesForNextTurn = []
        if via == .siri { notes.append(Self.misheardNote) }
        // Said mid-turn, Claude Code takes it up at its next step.
        do {
            try connection.send([
                "type": "user",
                "message": ["role": "user", "content": Self.content(text, attachments: attachments, notes: notes)],
                "parent_tool_use_id": .null,
                "session_id": "",
            ])
        } catch {
            // The CLI has gone. Whatever reads its output reports that.
            throw Abort(.serviceUnavailable, reason: "\(character.name)'s Claude Code session has stopped")
        }
    }

    func interrupt() async {
        if await stopWaitingForLimit(), !(turnActive || !approvals.isEmpty || !helpers.isEmpty) {
            await hub.emit(.statusChanged(.idle, stopReason: .interrupted))
            return
        }
        guard let connection, turnActive || !approvals.isEmpty || !helpers.isEmpty else { return }
        if turnActive { swallowNextResult = true }
        turnActive = false
        try? connection.send(Self.controlRequest(["subtype": "interrupt"]))
        // Helpers in the background aren't stopped by the interrupt.
        for helper in helpers.values where helper.inBackground {
            if let taskID = helper.taskID {
                try? connection.send(Self.controlRequest(["subtype": "stop_task", "task_id": .string(taskID)]))
            }
        }
        await callEveryoneBack()
        await setActivity(nil)
        await hub.emit(.statusChanged(.idle, stopReason: .interrupted))
    }

    func decide(approvalID: String, allow: Bool) async throws {
        guard await settle(approvalID, allow: allow, as: allow ? .allowed : .denied) else {
            throw Abort(.notFound, reason: "No such approval")
        }
        if approvals.isEmpty, turnActive {
            await hub.emit(.statusChanged(.running, stopReason: nil))
        }
    }

    func setAutoApprove(_ enabled: Bool) async {
        await hub.setAutoApprove(enabled)
        guard enabled, !approvals.isEmpty else { return }
        for id in approvals.keys {
            _ = await settle(id, allow: true, as: .autoApproved)
        }
        if approvals.isEmpty, turnActive {
            await hub.emit(.statusChanged(.running, stopReason: nil))
        }
    }

    func setModel(_ choice: ClaudeModel?) async throws {
        let model = choice ?? character.model
        let was = self.model
        await choices?.choose(choice, for: character)
        self.model = model
        await hub.setModel(model)
        guard model != was else { return }
        logger.notice("\(character.name) runs on \(model?.rawValue ?? "Claude Code's default") from now on")
        if let connection {
            // At its next call to the model, even in the middle of a turn.
            let id = UUID().uuidString
            modelSwitch = (id, was)
            try? connection.send(Self.controlRequest(["subtype": "set_model", "model": model.map { .string($0.rawValue) } ?? .null], id: id))
        } else if context != SessionContext(), let model, let resolved = await models?.resolved(model) {
            // It starts on it next time; the ring says so already.
            context.model = resolved
            await sayContext()
        }
    }

    func reset() async {
        await stopWaitingForLimit()
        connection?.close()
        connection = nil
        claudeSessionID = nil
        sessionTools = nil
        turnActive = false
        swallowNextResult = false
        lastReply = nil
        rateLimit = nil
        hitLimit = false
        limitNotice = nil
        activity = nil
        forgetContextQuestion()
        context = SessionContext()
        contextSaid = nil
        lastCalls = [:]
        turnWindow = nil
        compactionWindow = nil
        uploadsFolder = nil
        notesForNextTurn = []
        await callEveryoneBack()
        await hub.startConversation()
        // The files of the conversation that ended go with it.
        if let uploads, let conversation = await hub.state.conversationID {
            await uploads.begin(conversation, for: character.id)
        }
    }

    func shutdown() async {
        // What it waits for stays in `continues`, for the next start.
        waitingForLimit?.cancel()
        waitingForLimit = nil
        connection?.close()
        connection = nil
    }

    // MARK: The usage limit

    /// Waits for the limit `waiting` ran into before the server restarted,
    /// and carries on in its Claude Code session after it resets: straight
    /// after starting if it has reset already.
    /// It carries on with the files of the conversation it was in, too,
    /// which the server kept when it started.
    func carryOn(after waiting: PendingContinues.Entry) async {
        claudeSessionID = waiting.claudeSessionID
        if let uploads, let conversation = waiting.conversationID {
            await uploads.begin(conversation, for: character.id)
        }
        let soonest = clock.now().addingTimeInterval(Self.afterStart)
        let resumesAt = max(waiting.resetsAt.addingTimeInterval(Self.afterReset), soonest)
        await wait(until: resumesAt, for: waiting)
        logger.notice("\(character.name) is still waiting for the usage limit to reset, and carries on at \(resumesAt)")
        await hub.emit(.statusChanged(.idle, stopReason: .usageLimit, resumesAt: resumesAt))
    }

    /// Remembers that the character waits for the limit to reset, and
    /// carries on at `resumesAt`.
    private func wait(until resumesAt: Date, for waiting: PendingContinues.Entry) async {
        waitingForLimit?.cancel()
        await continues.set(waiting)
        let clock = self.clock
        waitingForLimit = Task { [weak self] in
            do {
                try await clock.sleep(until: resumesAt)
            } catch {
                return // called off
            }
            await self?.continueAfterLimit()
        }
    }

    /// Calls off carrying on after the limit. Returns whether it was waiting.
    @discardableResult
    private func stopWaitingForLimit() async -> Bool {
        guard let waitingForLimit else { return false }
        waitingForLimit.cancel()
        self.waitingForLimit = nil
        await continues.remove(character.id)
        logger.info("\(character.name) no longer waits for the usage limit")
        return true
    }

    /// The limit has reset: tells the character to carry on.
    private func continueAfterLimit() async {
        guard waitingForLimit != nil, !Task.isCancelled else { return }
        waitingForLimit = nil
        await continues.remove(character.id)
        guard approvals.isEmpty else { return }
        logger.notice("The usage limit has reset, so \(character.name) carries on")
        do {
            try await say(Self.pleaseContinue, as: Message.aLife)
        } catch {
            let reason = (error as? AbortError)?.reason ?? "\(error)"
            await hub.emit(.message(Message(kind: .error, speaker: character.name, text: "Couldn't carry on after the usage limit: \(reason)")))
            turnActive = false
            await hub.emit(.statusChanged(.idle, stopReason: .endTurn))
        }
    }

    // MARK: The CLI

    private func startIfNeeded() throws -> any ClaudeCodeConnection {
        if let connection { return connection }
        let connection: any ClaudeCodeConnection
        do {
            connection = try claudeCode.launch(arguments, in: character.workspace, for: character.id, home: home?.root)
        } catch {
            logger.error("Couldn't start Claude Code for \(character.name): \(error)")
            throw Abort(.serviceUnavailable, reason: "Couldn't start Claude Code for \(character.name): \(error)")
        }
        self.connection = connection
        logger.info("Started Claude Code for \(character.name)")
        let initialize = UUID().uuidString
        initializeRequest = initialize
        modelSwitch = nil
        try? connection.send(Self.controlRequest(["subtype": "initialize"], id: initialize))
        askAboutContext(connection)
        Task { [weak self] in
            for await message in connection.messages {
                await self?.handle(message, from: connection)
            }
            await self?.ended(connection)
        }
        return connection
    }

    private func handle(_ message: JSONValue, from connection: any ClaudeCodeConnection) async {
        guard connection === self.connection else { return } // from before a reset
        if let sessionID = message["session_id"]?.string, !sessionID.isEmpty, sessionID != claudeSessionID {
            claudeSessionID = sessionID
            logger.info("\(character.name) is Claude Code session \(sessionID)")
        }
        switch message["type"]?.string {
        case "rate_limit_event":
            if let info = UsageLimit.Info(message["rate_limit_info"]) {
                rateLimit = info
                if let reading = info.fiveHourWindow(readAt: clock.now()) {
                    await usage?.record(reading)
                }
            }
        case "assistant": await handleAssistant(message)
        case "user": await handleToolResults(message)
        case "system": await handleSystem(message)
        case "result": await handleResult(message)
        case "control_request": await handleControlRequest(message, from: connection)
        case "control_response": await handleControlResponse(message, from: connection)
        case "control_cancel_request": await withdrawApproval(message["request_id"]?.string)
        default: break
        }
    }

    /// Something the character, or one of its helpers, says or does.
    private func handleAssistant(_ message: JSONValue) async {
        let fromHelper = message["parent_tool_use_id"]?.string != nil
        if !fromHelper, !turnActive, !swallowNextResult {
            // It took up something without being asked, such as a helper's
            // report from the background.
            turnActive = true
            await hub.emit(.statusChanged(.running, stopReason: nil))
        }
        await noteContext(of: message, fromHelper: fromHelper)
        for block in message["message"]?["content"]?.array ?? [] {
            switch block["type"]?.string {
            case "text" where !fromHelper:
                let text = (block["text"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                lastReply = text
                if let error = message["error"], UsageLimit.isLimit(error: error.string, text: text) {
                    // Shown when the turn ends, unless it is waited out.
                    hitLimit = true
                    limitNotice = text
                    continue
                }
                let kind: Message.Kind = message["error"] == nil ? .agent : .error
                await hub.emit(.message(Message(kind: kind, speaker: character.name, text: text)))
            case "tool_use":
                guard let id = block["id"]?.string, let name = block["name"]?.string else { continue }
                if !fromHelper {
                    let input = Self.isAgentTool(name)
                        ? block["input"]?["description"]?.string ?? ""
                        : Self.summarise(block["input"])
                    await hub.emit(.toolUsed(ToolUse(id: id, toolName: name, input: input)))
                }
                if Self.isAgentTool(name) {
                    let input = block["input"]
                    await sendOff(
                        id: id,
                        task: input?["description"]?.string,
                        agentType: input?["subagent_type"]?.string,
                        inBackground: input?["run_in_background"]?.bool ?? false
                    )
                }
                if !fromHelper {
                    await setActivity(Self.isAgentTool(name) ? "agent" : name.lowercased())
                }
            default:
                break
            }
        }
    }

    /// The results of tool calls, which end a helper's errand when the call
    /// sent one off.
    private func handleToolResults(_ message: JSONValue) async {
        var sawResult = false
        for block in message["message"]?["content"]?.array ?? [] where block["type"]?.string == "tool_result" {
            sawResult = true
            if let id = block["tool_use_id"]?.string, let helper = helpers[id], !helper.inBackground {
                await reportedBack(id)
            }
        }
        if sawResult, message["parent_tool_use_id"]?.string == nil {
            await setActivity(helpers.values.contains { !$0.inBackground } ? "agent" : nil)
        }
        if sawResult {
            // A tool, its own or a helper's, may have saved a file for you.
            await collectHandedBack()
        }
    }

    /// Claude Code's own reports. The ones about tasks follow subagents,
    /// including those in the background.
    private func handleSystem(_ message: JSONValue) async {
        switch message["subtype"]?.string {
        case "init":
            sessionTools = message["tools"]?.array?.compactMap(\.string)
            if let model = message["model"]?.string, !model.isEmpty {
                context.model = model
                await sayContext()
            }
        case "compact_boundary":
            // Most of the context has gone.
            if let connection { askAboutContext(connection) }
        case "task_started":
            // Background shell commands are tasks too.
            let taskType = message["task_type"]?.string ?? "local_agent"
            guard taskType == "local_agent", let id = message["tool_use_id"]?.string else { return }
            await sendOff(
                id: id,
                task: message["description"]?.string,
                agentType: message["subagent_type"]?.string,
                inBackground: message["is_backgrounded"]?.bool ?? false
            )
            helpers[id]?.taskID = message["task_id"]?.string
            if let inBackground = message["is_backgrounded"]?.bool {
                helpers[id]?.inBackground = inBackground
            }
        case "task_notification":
            if let id = message["tool_use_id"]?.string, helpers[id] != nil {
                await reportedBack(id)
            } else if let taskID = message["task_id"]?.string {
                await reportedBack(taskID: taskID)
            }
        case "task_updated":
            let status = message["patch"]?["status"]?.string ?? ""
            if ["completed", "failed", "killed", "stopped", "cancelled"].contains(status),
               let taskID = message["task_id"]?.string
            {
                await reportedBack(taskID: taskID)
            }
        default:
            break
        }
    }

    /// The end of a turn.
    private func handleResult(_ message: JSONValue) async {
        await collectHandedBack()
        if let window = Self.contextWindow(in: message["modelUsage"], for: context.model) {
            turnWindow = window
            context.contextWindow = compactionWindow ?? window
            await sayContext()
        }
        if let connection { askAboutContext(connection) }
        // Helpers in the foreground can't outlive the turn that sent them.
        for (id, helper) in helpers where !helper.inBackground {
            await reportedBack(id)
        }
        await setActivity(nil)
        let reply = lastReply
        lastReply = nil
        var hitLimit = self.hitLimit
        let limitNotice = self.limitNotice
        self.hitLimit = false
        self.limitNotice = nil
        if swallowNextResult {
            swallowNextResult = false
            return
        }

        let result = (message["result"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let isError = message["is_error"]?.bool == true
        if isError, UsageLimit.isLimit(error: nil, text: result) || rateLimit?.status == "rejected" {
            hitLimit = true
        }
        // The 5-hour limit is waited out; any other is an error, as ever.
        var resumesAt: Date?
        if hitLimit, approvals.isEmpty, let claudeSessionID,
           let resetsAt = UsageLimit.fiveHourReset(info: rateLimit, text: limitNotice ?? result, now: clock.now())
        {
            let at = resetsAt.addingTimeInterval(Self.afterReset)
            // Its files are kept for it across a restart, too.
            let conversation = await uploads?.conversation(of: character.id)
            await wait(until: at, for: PendingContinues.Entry(character: character.id, claudeSessionID: claudeSessionID, resetsAt: resetsAt, conversationID: conversation))
            await usage?.record(UsageWindow(utilization: 1, resetsAt: resetsAt, readAt: clock.now())) // all used
            logger.notice("\(character.name) ran into the 5-hour usage limit, which resets at \(resetsAt), and carries on at \(at)")
            resumesAt = at
        } else {
            if let limitNotice {
                await hub.emit(.message(Message(kind: .error, speaker: character.name, text: limitNotice)))
            }
            if isError {
                let errors = message["errors"]?.array?.compactMap(\.string).joined(separator: " ") ?? ""
                let text = [result, errors].first { !$0.isEmpty }
                    ?? "Claude Code stopped (\(message["subtype"]?.string ?? "error"))."
                if text != reply {
                    await hub.emit(.message(Message(kind: .error, speaker: character.name, text: text)))
                }
            } else if reply == nil, !result.isEmpty {
                await hub.emit(.message(Message(kind: .agent, speaker: character.name, text: result)))
            }
        }
        if approvals.isEmpty {
            turnActive = false
            await hub.emit(.statusChanged(.idle, stopReason: resumesAt == nil ? .endTurn : .usageLimit, resumesAt: resumesAt))
        }
    }

    private func handleControlRequest(_ message: JSONValue, from connection: any ClaudeCodeConnection) async {
        guard let requestID = message["request_id"]?.string, let request = message["request"] else { return }
        guard request["subtype"]?.string == "can_use_tool" else {
            // Hooks, MCP servers and the like, which this server doesn't host.
            let subtype = request["subtype"]?.string ?? "this request"
            try? connection.send(Self.controlError(to: requestID, "a*life doesn't handle \(subtype)"))
            return
        }
        if isInHome(request) {
            // Its memories and notes, which nobody is asked about, should
            // Claude Code ask despite the settings.
            try? connection.send(Self.controlResponse(to: requestID, ["behavior": "allow", "updatedInput": request["input"] ?? [:]]))
            return
        }
        let toolName = request["display_name"]?.string ?? request["tool_name"]?.string ?? "a tool"
        var input = Self.describe(request)
        if let agentID = request["agent_id"]?.string,
           let helper = helpers.values.first(where: { $0.taskID == agentID })
        {
            input = "\(helper.agentType ?? "Its helper"): \(input)"
        }
        let startsWaiting = approvals.isEmpty
        approvals[requestID] = request["input"] ?? [:]
        let approval = Approval(id: requestID, toolName: toolName, input: input, toolUseID: request["tool_use_id"]?.string)
        // Asked in the conversation all the same, so you can see what was let through.
        await hub.emit(.approvalRequested(approval))
        if await hub.state.autoApprove {
            _ = await settle(requestID, allow: true, as: .autoApproved)
        } else if startsWaiting {
            await hub.emit(.statusChanged(.idle, stopReason: .requiresAction))
        }
    }

    /// Gives Claude Code the answer to a tool call that waits for one, and
    /// says how it was settled. Returns `false` if it no longer waits.
    private func settle(_ approvalID: String, allow: Bool, as outcome: ApprovalOutcome) async -> Bool {
        guard let input = approvals.removeValue(forKey: approvalID) else { return false }
        let decision: JSONValue = allow
            ? ["behavior": "allow", "updatedInput": input]
            : ["behavior": "deny", "message": "The person you're working for said no to this."]
        try? connection?.send(Self.controlResponse(to: approvalID, decision))
        await hub.emit(.approvalResolved(approvalID: approvalID, outcome: outcome))
        return true
    }

    /// Claude Code no longer needs an answer, such as after an interrupt.
    private func withdrawApproval(_ requestID: String?) async {
        guard let requestID, approvals.removeValue(forKey: requestID) != nil else { return }
        await hub.emit(.approvalResolved(approvalID: requestID, outcome: .withdrawn))
        if approvals.isEmpty, turnActive {
            await hub.emit(.statusChanged(.running, stopReason: nil))
        }
    }

    /// The CLI has exited.
    private func ended(_ connection: any ClaudeCodeConnection) async {
        guard connection === self.connection else { return } // stopped on purpose
        self.connection = nil
        forgetContextQuestion() // the next run is asked afresh
        modelSwitch = nil // the next run starts on the model it has now
        let wasWorking = turnActive || !approvals.isEmpty || !helpers.isEmpty
        turnActive = false
        swallowNextResult = false
        lastReply = nil
        await callEveryoneBack()
        await setActivity(nil)
        let diagnostics = connection.diagnostics()
        logger.warning("Claude Code for \(character.name) stopped. \(diagnostics)")
        guard wasWorking else { return } // the next message starts it again
        var text = "Claude Code stopped unexpectedly."
        if !diagnostics.isEmpty { text += " " + diagnostics }
        await hub.emit(.message(Message(kind: .error, speaker: character.name, text: text)))
        await hub.emit(.statusChanged(.idle, stopReason: .endTurn))
    }

    // MARK: How full the context is

    /// Asks Claude Code how full the context is and where it compacts,
    /// unless it refused before. Only one question is out at a time; asked
    /// meanwhile, it is asked again once the answer comes.
    private func askAboutContext(_ connection: any ClaudeCodeConnection) {
        guard !contextRefused else { return }
        guard contextQuestion == nil else {
            asksAboutContextAgain = true
            return
        }
        let id = UUID().uuidString
        contextQuestion = id
        try? connection.send(Self.controlRequest(["subtype": "get_context_usage"], id: id))
    }

    private func forgetContextQuestion() {
        contextQuestion = nil
        asksAboutContextAgain = false
        contextRefused = false
    }

    /// Claude Code's answer to a control request. Only the answers to
    /// `initialize`, to switching the model and to the question about the
    /// context are read.
    private func handleControlResponse(_ message: JSONValue, from connection: any ClaudeCodeConnection) async {
        let response = message["response"]
        guard let id = response?["request_id"]?.string else { return }
        if id == initializeRequest {
            initializeRequest = nil
            await models?.learn(from: response?["response"])
            return
        }
        if let modelSwitch, id == modelSwitch.id {
            self.modelSwitch = nil
            await switched(response, from: modelSwitch.was)
            return
        }
        guard id == contextQuestion else { return }
        contextQuestion = nil
        if response?["subtype"]?.string == "success", let answer = response?["response"] {
            if let model = answer["model"]?.string, !model.isEmpty { context.model = model }
            if let total = answer["totalTokens"]?.number { context.usedTokens = Int(total) }
            let enabled = answer["isAutoCompactEnabled"]?.bool
            context.autoCompact = enabled
            context.compactsAt = enabled == false ? nil : answer["autoCompactThreshold"]?.number.map { Int($0) }
            compactionWindow = answer["maxTokens"]?.number.map { Int($0) }
            context.contextWindow = compactionWindow ?? turnWindow
            await sayContext()
        } else {
            contextRefused = true
            asksAboutContextAgain = false
            let reason = response?["error"]?.string ?? "no reason given"
            logger.info("Claude Code won't say how full \(character.name)'s context is (\(reason)), so it is measured against the window")
        }
        if asksAboutContextAgain {
            asksAboutContextAgain = false
            askAboutContext(connection)
        }
    }

    /// Claude Code's answer to switching the model: on success, the model it
    /// now runs on, as a full id, for the context ring; otherwise the
    /// character stays on the one it had, `was`, and says why.
    private func switched(_ response: JSONValue?, from was: ClaudeModel?) async {
        if response?["subtype"]?.string == "success" {
            if let resolved = response?["response"]?["model"]?.string, !resolved.isEmpty {
                context.model = resolved
                await sayContext()
            }
            return
        }
        let reason = response?["error"]?.string ?? "no reason given"
        let wanted = model?.name ?? "Claude Code's default"
        logger.warning("Claude Code wouldn't switch \(character.name) to \(wanted): \(reason)")
        model = was
        await choices?.choose(was, for: character)
        await hub.setModel(was)
        await hub.emit(.message(Message(kind: .error, speaker: character.name, text: "Couldn't switch \(character.name) to \(wanted): \(reason)")))
    }

    /// The tokens of a reply, which count towards those the session has gone
    /// through, and, for one of the character's own, its model and how full
    /// its context is. A helper's context is its own.
    private func noteContext(of message: JSONValue, fromHelper: Bool) async {
        let model = message["message"]?["model"]?.string
        // Claude Code's own notices, such as running into a limit, weren't
        // a call to the model, and say nothing about the context.
        guard model != "<synthetic>" else { return }
        let used = Self.usedTokens(message["message"]?["usage"])
        if let used {
            countSpent(used, by: message["parent_tool_use_id"]?.string ?? "", call: message["message"]?["id"]?.string)
        }
        if !fromHelper {
            if let model, !model.isEmpty {
                context.model = model
            }
            if let used {
                context.usedTokens = used
            }
        }
        await sayContext()
    }

    /// Adds a call's tokens to those the session has gone through. Claude
    /// Code writes a line for each part of a reply, each with the whole
    /// call's tokens, so a line from the same call as `caller`'s last one
    /// (by its message's id, or, without ids, any) takes the place of what
    /// that one counted rather than adding to it.
    private func countSpent(_ tokens: Int, by caller: String, call: String?) {
        var spent = context.spentTokens ?? 0
        if let last = lastCalls[caller], last.id == call {
            spent -= last.tokens
        }
        lastCalls[caller] = (call, tokens)
        context.spentTokens = spent + tokens
    }

    /// Says how full the context is, if that has changed and anything is known.
    private func sayContext() async {
        guard context != contextSaid, context != SessionContext() else { return }
        contextSaid = context
        await hub.emit(.contextChanged(context))
    }

    /// The tokens a call's `usage` leaves in the context: what went in,
    /// read from the cache or written to it, and what came out.
    static func usedTokens(_ usage: JSONValue?) -> Int? {
        guard let usage else { return nil }
        let parts = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens"]
            .compactMap { usage[$0]?.number }
        guard !parts.isEmpty else { return nil }
        return Int(parts.reduce(0, +))
    }

    /// The context window a turn's `modelUsage` gives for `model`: its own
    /// entry, or one for the same model without a suffix such as `[1m]`, or
    /// the only entry when the model isn't known. Other models' entries,
    /// such as one for small jobs on the side, are left alone.
    static func contextWindow(in modelUsage: JSONValue?, for model: String?) -> Int? {
        guard let entries = modelUsage?.object, !entries.isEmpty else { return nil }
        func window(_ entry: JSONValue?) -> Int? {
            guard let window = entry?["contextWindow"]?.number, window > 0 else { return nil }
            return Int(window)
        }
        guard let model else {
            return entries.count == 1 ? window(entries.first?.value) : nil
        }
        if let exact = window(entries[model]) { return exact }
        func base(_ id: String) -> Substring { id.split(separator: "[", maxSplits: 1).first ?? Substring(id) }
        let match = entries.keys.sorted().first { base($0) == base(model) || base($0).hasPrefix(base(model)) || base(model).hasPrefix(base($0)) }
        return match.flatMap { window(entries[$0]) }
    }

    // MARK: Helpers

    private func sendOff(id: String, task: String?, agentType: String?, inBackground: Bool) async {
        guard helpers[id] == nil else { return }
        helpers[id] = HelperOut(agentType: agentType, inBackground: inBackground)
        let task = [task, agentType].compactMap { $0 }.first { !$0.isEmpty } ?? "Helping out"
        await hub.emit(.subagentStarted(Subagent(id: id, task: task)))
    }

    private func reportedBack(_ id: String) async {
        guard helpers.removeValue(forKey: id) != nil else { return }
        await hub.emit(.subagentFinished(subagentID: id))
    }

    private func reportedBack(taskID: String) async {
        for (id, helper) in helpers where helper.taskID == taskID {
            await reportedBack(id)
        }
    }

    /// Withdraws every pending approval and calls every helper back.
    private func callEveryoneBack() async {
        let withdrawn = approvals.keys
        let calledBack = helpers.keys
        approvals = [:]
        helpers = [:]
        for id in withdrawn {
            await hub.emit(.approvalResolved(approvalID: id, outcome: .withdrawn))
        }
        for id in calledBack {
            await hub.emit(.subagentFinished(subagentID: id))
        }
    }

    private func setActivity(_ activity: String?) async {
        guard activity != self.activity else { return }
        self.activity = activity
        await hub.emit(.activityChanged(activity))
    }

    // MARK: Files handed over

    /// Hands you whatever the character has saved for you since it was last
    /// looked at, each where it is in the conversation now. One too big to
    /// hand over is logged, and the character is told with what it is told
    /// next. Looked at after each tool's result and at the end of each turn,
    /// rather than all the time.
    private func collectHandedBack() async {
        guard let uploads else { return }
        let (handed, refused) = await uploads.collectHandedBack(by: character.id, speaker: character.name)
        for upload in handed {
            await hub.emit(.uploaded(upload))
        }
        notesForNextTurn += refused
    }

    /// The `content` of a stream-json `user` message: the text alone, as
    /// ever, if there are no files or notes; otherwise a picture block for
    /// each file Claude can look at as one, then a text block with what a*life
    /// has to say, the text, and a line for every file saying where it is.
    static func content(_ text: String, attachments: [Upload], notes: [String] = []) -> JSONValue {
        guard !attachments.isEmpty || !notes.isEmpty else { return .string(text) }
        var blocks: [JSONValue] = []
        for upload in attachments where upload.isInlineImage {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: upload.path)) else { continue }
            blocks.append([
                "type": "image",
                "source": ["type": "base64", "media_type": .string(upload.contentType.lowercased()), "data": .string(data.base64EncodedString())],
            ])
        }
        var parts = notes.map { "(From a*life: \($0))" }
        if !text.isEmpty { parts.append(text) }
        let lines = attachments.map { "Attached: \($0.filename) (\($0.contentType), \(Upload.describe(size: $0.size))) at \($0.path)" }
        if !lines.isEmpty { parts.append(lines.joined(separator: "\n")) }
        blocks.append(["type": "text", "text": .string(parts.joined(separator: "\n\n"))])
        return .array(blocks)
    }

    // MARK: Wire format

    /// The tool that sends a subagent off. Older versions call it `Task`.
    private static func isAgentTool(_ name: String) -> Bool {
        name == "Agent" || name == "Task"
    }

    /// What a tool call that needs permission would do, as text to show.
    static func describe(_ request: JSONValue) -> String {
        let input = request["input"]
        if let command = input?["command"]?.string { return command }
        if let description = request["description"]?.string, !description.isEmpty { return description }
        let summary = summarise(input)
        if !summary.isEmpty { return summary }
        guard let input, let json = try? input.encoded() else { return "" }
        let text = String(decoding: json, as: UTF8.self)
        return text.count > 500 ? String(text.prefix(500)) + "…" : text
    }

    /// What a tool call does in a few words, such as its command or the
    /// file it works on. Empty if there's nothing short to say.
    static func summarise(_ input: JSONValue?) -> String {
        for key in ["command", "file_path", "notebook_path", "path", "url", "query", "pattern", "description"] {
            if let value = input?[key]?.string, !value.isEmpty { return value }
        }
        return ""
    }

    private static func controlRequest(_ request: JSONValue, id: String = UUID().uuidString) -> JSONValue {
        ["type": "control_request", "request_id": .string(id), "request": request]
    }

    private static func controlResponse(to requestID: String, _ response: JSONValue) -> JSONValue {
        [
            "type": "control_response",
            "response": ["subtype": "success", "request_id": .string(requestID), "response": response],
        ]
    }

    private static func controlError(to requestID: String, _ error: String) -> JSONValue {
        [
            "type": "control_response",
            "response": ["subtype": "error", "request_id": .string(requestID), "error": .string(error)],
        ]
    }
}

import Foundation
import Vapor

/// Who plays the characters.
enum Players: Sendable {
    /// Each character is a Claude Code session of its own.
    case claudeCode(any ClaudeCodeLauncher)
    /// Each character plays a short script, and no model is called. Each
    /// step of the script takes `step`.
    case dummies(step: Duration)

    /// From the environment, for `cast` working on `lot`:
    ///
    /// - `ALIFE_BACKEND`: `claude` (the default) or `dummy`.
    /// - `ALIFE_REPO_DIR`: the a*life checkout the characters who work on
    ///   a*life work in, such as the Engineer. The checkout the server was
    ///   built from unless set.
    /// - `ALIFE_CLAUDE_PATH`: the `claude` command, if it isn't on the `PATH`.
    /// - `ALIFE_PROJECTS_DIR`: where the projects that are git repositories
    ///   are cloned, a directory per character. `~/a-life-projects` unless set.
    ///
    /// It clones each such project that isn't cloned yet, and says where
    /// each character works.
    static func fromEnvironment(for cast: [Character], lot: URL, logger: Logger) throws -> Players {
        let environment = ProcessInfo.processInfo.environment
        if let model = environment["ALIFE_CLAUDE_MODEL"], !model.isEmpty {
            // It chose the model for every character, before each had its own.
            logger.warning("ALIFE_CLAUDE_MODEL (\(model)) isn't read any more: give each agent a model in the agents file, or choose one in the app")
        }
        switch environment["ALIFE_BACKEND"]?.lowercased() ?? "claude" {
        case "dummy", "dummies":
            return .dummies(step: .milliseconds(1500))
        case "claude":
            guard let executable = ClaudeCode.findExecutable(in: environment) else {
                throw ConfigurationError(
                    "Couldn't find the claude command. Install Claude Code, or set ALIFE_CLAUDE_PATH to it. "
                        + "To try the server without it, set ALIFE_BACKEND=dummy."
                )
            }
            let repository = try ClaudeCode.findRepository(in: environment)
            logger.notice("The characters are Claude Code sessions (\(executable.path))")
            var claudeCode = ClaudeCode(executable: executable, lot: lot, repository: repository)
            // So the Team Lead can see who is on the lot, and add agents to it,
            // change them and take them away.
            claudeCode.agentsFile = Cast.file(in: environment)
            claudeCode.addedAgentsFile = Cast.addedFile(in: environment)
            claudeCode.agentOverridesFile = Cast.overridesFile(in: environment)
            claudeCode.serverCommand = Bundle.main.executableURL
            for character in cast {
                prepare(character, for: &claudeCode, logger: logger)
            }
            return .claudeCode(claudeCode)
        case let other:
            throw ConfigurationError("ALIFE_BACKEND is \(other); it can be claude or dummy.")
        }
    }


    /// Gets `character` ready to start in `claudeCode`: says where it works,
    /// and clones its project first if that is a git repository (or several)
    /// that isn't cloned yet. A clone that fails only keeps its own
    /// character from starting. Used for each character when the server
    /// starts, and for each one that joins the lot later.
    static func prepare(_ character: Character, for claudeCode: inout ClaudeCode, logger: Logger) {
        let lot = claudeCode.lot
        let repository = claudeCode.repository
        let projects = ClaudeCode.projectsDirectory(in: ProcessInfo.processInfo.environment)
        let name = character.name
        switch character.workspace {
        case .lot:
            logger.notice("\(name) works on the lot, in \(lot.path)")
        case .aLife:
            if let repository {
                logger.notice("\(name) works on a*life, in \(repository.path)")
            } else {
                logger.warning("There's no a*life checkout for \(name) to work in. Set ALIFE_REPO_DIR to one.")
            }
        case .project(let project):
            switch project.source {
            case .directory(let directory):
                logger.notice("\(name) works on a project, in \(directory.path)")
            case .repository(let address, let branch):
                // A clone that fails only keeps its own character
                // from starting, as a missing a*life checkout does.
                do {
                    switch try ClaudeCode.checkOut(address, branch: branch, for: project.id, in: projects) {
                    case .cloned(let clone):
                        logger.notice("\(name) works on \(address), cloned just now into \(clone.path)")
                        claudeCode.clones[project.id] = .success(clone)
                    case .reused(let clone):
                        logger.notice("\(name) works on \(address), in its clone from before, \(clone.path), as it is")
                        claudeCode.clones[project.id] = .success(clone)
                    }
                } catch {
                    let problem = error as? ConfigurationError ?? ConfigurationError("\(error)")
                    logger.error("\(name) can't start until this is fixed: \(problem)")
                    claudeCode.clones[project.id] = .failure(problem)
                }
            case .repositories(let repositories):
                // As with one repository: if any can't be cloned,
                // only this character is kept from starting.
                var problems: [String] = []
                for (repository, checkout) in zip(repositories, ClaudeCode.checkOut(repositories, for: project.id, in: projects)) {
                    switch checkout {
                    case .success(.cloned(let clone)):
                        logger.notice("\(name) works on \(repository.address), cloned just now into \(clone.path)")
                    case .success(.reused(let clone)):
                        logger.notice("\(name) works on \(repository.address), in its clone from before, \(clone.path), as it is")
                    case .failure(let problem):
                        logger.error("\(name) can't start until this is fixed: \(problem)")
                        if !problems.contains(problem.description) { problems.append(problem.description) }
                    }
                }
                let directory = projects.appendingPathComponent(project.id, isDirectory: true)
                if problems.isEmpty {
                    logger.notice("\(name) works on its \(repositories.count) repos side by side, in \(directory.path)")
                    claudeCode.clones[project.id] = .success(directory)
                } else {
                    claudeCode.clones[project.id] = .failure(ConfigurationError(problems.joined(separator: " ")))
                }
            }
        }
    }

    /// The directory the characters work in: `ALIFE_LOT_DIR`, or
    /// `~/a-life-lot` unless it is set. It is made if it isn't there.
    static func lotDirectory(in environment: [String: String] = ProcessInfo.processInfo.environment) throws -> URL {
        let lot = environment["ALIFE_LOT_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("a-life-lot")
        try FileManager.default.createDirectory(at: lot, withIntermediateDirectories: true)
        return lot
    }

    /// Where the server keeps what it must remember between starts, such as
    /// the characters waiting for the usage limit to reset
    /// (`continues.json`), the last usage reading (`usage.json`), the
    /// models chosen in the app (`models.json`), the devices registered
    /// for notifications (`devices.json`) and the blueprints on the lot
    /// (`blueprints.json`):
    /// `ALIFE_STATE_DIR`, or `~/a-life-state` unless it
    /// is set. It is made when there is something to keep.
    static func stateDirectory(in environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        environment["ALIFE_STATE_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("a-life-state", isDirectory: true)
    }

    /// Where the voice model the front ends speak with is: `ALIFE_VOICE_DIR`,
    /// or `~/a-life-voice` unless it is set. It may not be there at all.
    static func voiceDirectory(in environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        environment["ALIFE_VOICE_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("a-life-voice")
    }
}

struct ConfigurationError: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

/// How the server sends push notifications: what sends them, or `nil` while
/// they're off, and the app's bundle id devices must register with, if it
/// is known.
struct PushSetup: Sendable {
    var sender: (any PushSender)?
    var topic: String?

    /// No notifications, and any bundle id may register.
    static let off = PushSetup(sender: nil, topic: nil)

    /// From the `ALIFE_APNS_*` settings: notifications through Apple if all
    /// four are set, or else off, saying why.
    static func fromEnvironment(_ app: Application) -> PushSetup {
        let settings = PushSettings.read()
        guard let credentials = settings.credentials else {
            app.logger.notice("\(settings.problem ?? "Push notifications are off. See Push notifications in the README.")")
            return PushSetup(sender: nil, topic: settings.topic)
        }
        app.logger.notice("Push notifications are on, for \(credentials.topic), with key \(credentials.keyID)")
        let sender = APNSPushSender(credentials: credentials, eventLoopGroup: app.eventLoopGroup, logger: app.logger)
        return PushSetup(sender: sender, topic: credentials.topic)
    }
}

/// Sets the server up with a session per character in `cast`, played by
/// `players`, the lot in `lotDirectory`, the voice model in
/// `voiceDirectory`, what it remembers between starts in `stateDirectory`,
/// push notifications as `push` says, and the devices that may use it as
/// `deviceTokens` says. Each is as the environment says
/// if `nil`: the cast is the built-in agents, the agents file's and the
/// added agents file's (see `Cast`), the lot is `ALIFE_LOT_DIR`, the voice
/// model `ALIFE_VOICE_DIR`, the state `ALIFE_STATE_DIR`, push
/// notifications the `ALIFE_APNS_*` settings and the devices the device
/// tokens in the state directory. Given `players` but no
/// `lotDirectory`, the lot stays empty, with no `voiceDirectory` there's no
/// voice model either, with no `stateDirectory` nothing is remembered, and
/// with no `push` no notifications are sent, and with no `deviceTokens`
/// nothing asks for a token: that is only for the tests, which start the
/// server themselves. The server as it runs always asks every request but
/// `/health` for a device token, and won't start while `ALIFE_TOKEN`, the
/// one shared token it used to have, is still set.
///
/// The files handed over in the conversations are kept in
/// `uploadsDirectory`: if `nil`, `ALIFE_UPLOADS_DIR`, or `uploads` in the
/// state directory. With neither, no files can be handed over. Those of
/// conversations that ended while the server wasn't running are thrown away
/// before anything else happens, but those of the characters waiting for
/// the usage limit, who carry on in their conversations.
///
/// Whether the server can be deployed from the app is as `deploys` says: if
/// `nil`, `ALIFE_DEPLOY_DIR` and `ALIFE_COMMIT` (see `Deploys`), unless
/// `players` is given, when it can't be.
///
/// Each character's home, where it keeps what it wants to remember, is made
/// with its session, in `homesDirectory`: if `nil`, `ALIFE_HOMES_DIR` (see
/// `AgentHomes`), unless `players` is given, when no homes are made. The
/// homes no character on the lot has are listed in the log, and that of an
/// agent the Team Lead takes away goes to `.departed`. A home made
/// just now gets the memories Claude Code kept for its character before,
/// brought over by `claudeMemories`: if `nil`, from `CLAUDE_CONFIG_DIR`
/// when the characters are Claude Code sessions, unless `players` is given,
/// when none are brought over (see `ClaudeMemoryImport`).
///
/// A `cast` that is given is everyone there is, and nobody joins or leaves
/// the lot unless `addedAgentsFile` names a file to watch, every
/// `teamWatchInterval`, for agents the Team Lead adds, and nobody changes
/// unless `agentOverridesFile` names a file of overrides to watch too.
func configure(
    _ app: Application,
    players playersGiven: Players? = nil,
    cast: [Character]? = nil,
    addedAgentsFile: URL? = nil,
    agentOverridesFile: URL? = nil,
    lotDirectory: URL? = nil,
    voiceDirectory: URL? = nil,
    stateDirectory: URL? = nil,
    uploadsDirectory: URL? = nil,
    homesDirectory: URL? = nil,
    claudeMemories claudeMemoriesGiven: ClaudeMemoryImport? = nil,
    push pushGiven: PushSetup? = nil,
    deviceTokens deviceTokensGiven: DeviceTokenGate? = nil,
    deploys deploysGiven: Deploys? = nil,
    lotSurveyInterval: Duration = .seconds(1),
    teamWatchInterval: Duration = .seconds(1),
    deviceTokenWatchInterval: Duration = .seconds(1)
) async throws {
    if playersGiven == nil {
        try DeviceTokens.refuseRetiredToken()
    }
    let layers: Cast.Layers
    var addedFile = addedAgentsFile
    var overridesFile = agentOverridesFile
    if let cast {
        layers = Cast.Layers(builtIn: cast, own: [], added: [])
    } else {
        layers = try loadCast(logger: app.logger)
        addedFile = Cast.addedFile(in: ProcessInfo.processInfo.environment)
        overridesFile = Cast.overridesFile(in: ProcessInfo.processInfo.environment)
    }
    let cast = layers.all
    var lotDirectory = lotDirectory
    var voiceDirectory = voiceDirectory
    var stateDirectory = stateDirectory
    let players: Players
    if let given = playersGiven {
        players = given
    } else {
        let directory = try lotDirectory ?? Players.lotDirectory()
        lotDirectory = directory
        voiceDirectory = voiceDirectory ?? Players.voiceDirectory()
        stateDirectory = stateDirectory ?? Players.stateDirectory()
        players = try Players.fromEnvironment(for: cast, lot: directory, logger: app.logger)
    }
    let pushSetup = pushGiven ?? (playersGiven == nil ? PushSetup.fromEnvironment(app) : .off)

    // Who may use the server: the devices with a token of their own.
    var deviceTokens = deviceTokensGiven
    if deviceTokens == nil, playersGiven == nil {
        deviceTokens = try DeviceTokenGate(state: stateDirectory ?? Players.stateDirectory(), logger: app.logger)
    }
    if let deviceTokens {
        let devices = await deviceTokens.devices
        if devices.isEmpty {
            app.logger.warning(
                "There are no device tokens yet in \(deviceTokens.file.path), so every request but /health is refused. Add one for each device with ALifeServer add-device <name>, such as add-device iphone (in Docker: docker compose run --rm a-life add-device iphone), and put the token it prints in the app's Settings. See Device tokens in a-life-server/README.md."
            )
        } else {
            app.logger.notice("Every request but /health needs a device token. The devices: \(devices.map(\.name).joined(separator: ", "))")
        }
        await deviceTokens.watch(every: deviceTokenWatchInterval)
    }

    // The characters' voices, for the front ends to download.
    if let voiceDirectory {
        if FileManager.default.fileExists(atPath: voiceDirectory.appendingPathComponent("bundle.json").path) {
            app.logger.notice("The characters speak with the voice model in \(voiceDirectory.path)")
        } else {
            app.logger.notice("There's no voice model in \(voiceDirectory.path), so the characters don't speak. See Voices in the README.")
        }
    }

    // What the characters build and plant shows up in the front ends, with
    // the blueprints you put down, which outlast a restart.
    let lot = LotHub(directory: lotDirectory, blueprintsFile: stateDirectory?.appendingPathComponent("blueprints.json"))
    if let lotDirectory {
        app.logger.notice("The lot is in \(lotDirectory.path). What's built in buildings/ and planted in garden/ there shows in the front ends.")
        let blueprints = await lot.blueprints
        if !blueprints.isEmpty {
            app.logger.notice("Blueprints still to be built: \(blueprints.map { "\($0.name) in \($0.file)" }.joined(separator: ", "))")
        }
        await lot.survey()
        await lot.watch(every: lotSurveyInterval)
    }

    // Who was waiting for the usage limit to reset when the server stopped.
    let continues = PendingContinues(file: stateDirectory?.appendingPathComponent("continues.json"), logger: app.logger)
    let waiting = await continues.all
    if let file = continues.file, !waiting.isEmpty {
        app.logger.notice("Waiting for the usage limit to reset, from \(file.path): \(waiting.keys.sorted().joined(separator: ", "))")
    }

    // The files handed over in the conversations, kept for as long as each
    // lasts. Those of the conversations that ended while the server wasn't
    // running go now, but those of the characters still waiting for the
    // usage limit, who carry on in theirs.
    var uploadsDirectory = uploadsDirectory
    if uploadsDirectory == nil, let stateDirectory {
        uploadsDirectory = playersGiven == nil
            ? UploadStore.directory(state: stateDirectory)
            : stateDirectory.appendingPathComponent("uploads", isDirectory: true)
    }
    let uploads = uploadsDirectory.map { UploadStore(directory: $0, logger: app.logger) }
    if let uploads {
        app.logger.notice("The files handed over in the conversations are kept in \(uploads.directory.path), for as long as each conversation lasts")
        let castIDs = Set(cast.map(\.id))
        let carriedOn = waiting.filter { castIDs.contains($0.key) }.compactMapValues(\.conversationID)
        await uploads.sweep(keeping: carriedOn)
    }

    // Each character's home, for what it keeps from one conversation to the
    // next. The dummies have them too, though their scripts don't use them.
    let homes = (homesDirectory ?? (playersGiven == nil ? AgentHomes.directory() : nil)).map { AgentHomes(directory: $0) }
    if let homes {
        app.logger.notice("The characters' homes are in \(homes.directory.path), a folder for each, named after its id")
    }
    // The memories Claude Code kept for the characters before they had
    // homes, brought into each home when it is made, and only then.
    var claudeMemories = claudeMemoriesGiven
    if claudeMemories == nil, playersGiven == nil, case .claudeCode(let launcher) = players, let claudeCode = launcher as? ClaudeCode {
        claudeMemories = ClaudeMemoryImport(claudeCode: claudeCode)
    }
    let memoriesToBring = homes == nil ? nil : claudeMemories
    let newHomes = homes.map { homes in cast.filter { !homes.hasHome(for: $0.id) } } ?? []

    // How much of the 5-hour usage window is used, as the characters' runs
    // say, and as it was when the server stopped. The dummies' made-up
    // readings aren't kept.
    var usageFile: URL?
    if case .claudeCode = players { usageFile = stateDirectory?.appendingPathComponent("usage.json") }
    let usage = UsageHub(file: usageFile, logger: app.logger)
    if let file = usageFile, let window = await usage.usage.window {
        app.logger.notice("The last usage reading, from \(file.path): \(window.utilization.map { "\(Int(($0 * 100).rounded()))%" } ?? "unknown") used, resetting at \(window.resetsAt)")
    }

    // The models chosen in the app, which outlast a restart; the dummies'
    // aren't kept. And which versions the models stand for, as the
    // server's Claude Code says.
    var choicesFile: URL?
    if case .claudeCode = players { choicesFile = stateDirectory?.appendingPathComponent("models.json") }
    let choices = ModelChoices(file: choicesFile, logger: app.logger)
    let models = ModelCatalog()
    if case .claudeCode(let claudeCode) = players {
        await models.ask(claudeCode, logger: app.logger)
    }

    // The avatars chosen in the app, which outlast a restart as the models
    // do; the dummies' aren't kept. And the avatars themselves, which the
    // front ends draw as they are, so they had better be right.
    var avatarChoicesFile: URL?
    if case .claudeCode = players { avatarChoicesFile = stateDirectory?.appendingPathComponent("avatars.json") }
    let avatarChoices = AvatarChoices(file: avatarChoicesFile, logger: app.logger)
    for problem in AvatarCatalogue.problems() {
        app.logger.error("The server's avatars aren't right, and the front ends may not draw them: \(problem)")
    }

    /// Makes the session of `character`: its hub, and what plays it. One
    /// that joins the lot while the server runs gets prepared first, as the
    /// ones there at the start were (`Players.prepare`).
    @Sendable func makeSession(_ character: Character, joining: Bool) async -> HostedSession {
        let model = await choices.model(for: character)
        if model != character.model, let model {
            app.logger.notice("\(character.name) runs on \(model.rawValue), as chosen in the app, rather than the agents file's \(character.model?.rawValue ?? "default")")
        }
        // An avatar the server doesn't have is as good as none.
        var fileAvatar = character.avatar
        if let id = fileAvatar, AvatarCatalogue.avatar(id) == nil {
            app.logger.warning("The agents file gives \(character.name) the avatar \"\(id)\", which the server doesn't have, so it is ignored. The avatars are \(AvatarCatalogue.ids).")
            fileAvatar = nil
        }
        let avatar = await avatarChoices.avatar(for: character.id, fileAvatar: fileAvatar)
        // Its home, made if it hasn't one yet. Without one it still plays,
        // with nowhere to keep what it remembers.
        var home: AgentHome?
        if let homes {
            let folder = homes.folder(for: character.id).path
            let isNew = !homes.hasHome(for: character.id)
            do {
                let made = try homes.home(for: character)
                home = made
                if isNew {
                    app.logger.notice("Made \(character.name)'s home, in \(folder)")
                    // What Claude Code remembered for it, once, into its
                    // new home. One that joins later may have shared it
                    // with those there at the start.
                    if let memoriesToBring {
                        let sharers = cast.contains { $0.id == character.id } ? cast : cast + [character]
                        do {
                            if let brought = try memoriesToBring.bringOverIfAny(for: character, among: sharers, into: made) {
                                app.logger.notice("Brought \(ClaudeMemoryImport.describe(brought, of: character.name)) over into its home")
                            }
                        } catch {
                            app.logger.error("Couldn't bring \(character.name)'s memories from Claude Code over into its home in \(folder): \(error)")
                        }
                    }
                }
            } catch {
                app.logger.error("Couldn't make \(character.name)'s home in \(folder): \(error)")
            }
        }
        let hub = SessionHub(
            id: character.id, name: character.name, color: character.color, about: character.about, model: model, fileModel: character.model,
            avatar: avatar, fileAvatar: fileAvatar
        )
        // The one place that chooses what plays each character.
        let backend: any SessionBackend
        switch players {
        case .claudeCode(var launcher):
            if joining, let claudeCode = launcher as? ClaudeCode {
                // Cloning can take a while, so not on the team's own time.
                let logger = app.logger
                launcher = await Task.detached {
                    var prepared = claudeCode
                    Players.prepare(character, for: &prepared, logger: logger)
                    return prepared
                }.value
            }
            backend = ClaudeCharacter(
                character, hub: hub, claudeCode: launcher, logger: app.logger, continues: continues, usage: usage,
                model: model, choices: choices, models: models, uploads: uploads, home: home
            )
        case .dummies(let step):
            backend = DummyCharacter(character, hub: hub, step: step, usage: usage, uploads: uploads, home: home)
        }
        await backend.reset() // starts the first conversation, and forgets what it waited for
        if !joining, let claude = backend as? ClaudeCharacter, let entry = waiting[character.id] {
            await claude.carryOn(after: entry)
        }
        return HostedSession(id: character.id, hub: hub, backend: backend)
    }

    var sessions: [HostedSession] = []
    for character in cast {
        sessions.append(await makeSession(character, joining: false))
    }

    // The homes nobody on the lot has: those of agents taken out of the
    // agents file by hand, or given a new id.
    if let homes {
        let unclaimed = homes.unclaimed(by: cast)
        if let first = unclaimed.first {
            let path = homes.directory.path
            app.logger.notice(
                "No character on the lot has these homes in \(path), so they are left as they are: \(unclaimed.joined(separator: ", ")). An agent that comes back with the same id finds its home again. To give one to an agent with a new id, stop the server and move it, such as mv \(path)/\(first) \(path)/<new id>."
            )
        }
    }
    // The memories Claude Code kept where no character on the lot works,
    // said once, at the start that made the homes they could have gone to.
    if let memoriesToBring, !newHomes.isEmpty {
        let unclaimed = memoriesToBring.unclaimedFolders(by: cast)
        if !unclaimed.isEmpty {
            app.logger.notice(
                "Claude Code kept memories in these folders, where no character on the lot works, so they weren't brought into any home and are left as they are: \(unclaimed.map(\.path).joined(separator: ", "))"
            )
        }
    }

    // The devices registered for notifications, and telling them when any
    // character finishes its work. They're kept whoever plays the
    // characters, since they're the phones', not the characters'.
    let devices = DeviceRegistry(file: stateDirectory?.appendingPathComponent("devices.json"), logger: app.logger)
    let push = PushNotifier(registry: devices, sender: pushSetup.sender, topic: pushSetup.topic, logger: app.logger)
    await push.follow(sessions)
    if push.isEnabled {
        let count = await devices.all.count
        app.logger.notice("\(count) device(s) registered for notifications")
    }

    // Who is on the lot from here on: agents the Team Lead adds join it,
    // and ones it takes away leave it, as the added agents file says, and
    // ones it changes come back as they are now, as the overrides say.
    let team = Team(
        sessions: sessions, cast: layers, ownSource: Cast.file(in: ProcessInfo.processInfo.environment).path, addedFile: addedFile,
        overridesFile: overridesFile,
        make: { await makeSession($0, joining: true) },
        joined: { await push.follow([$0]) },
        left: { session in
            await push.unfollow(session.id)
            // Its files go with it.
            await uploads?.remove(character: session.id)
        },
        departed: { session in
            // Taken away by the Team Lead, its home goes to .departed rather
            // than being deleted, so an agent added later with the same id
            // starts afresh, and its memories can still be moved back by hand.
            guard let homes else { return }
            do {
                if let moved = try homes.depart(session.id) {
                    app.logger.notice("\(session.id)'s home is moved to \(moved.path), where it stays until you delete it. To give it back to an agent, stop the server and move it to \(homes.directory.path)/<its id>.")
                }
            } catch {
                app.logger.error("Couldn't move \(session.id)'s home, \(homes.folder(for: session.id).path), to \(homes.departed.path), so it stays where it is: \(error)")
            }
        },
        logger: app.logger
    )
    if let addedFile {
        app.logger.notice("The agents the Team Lead adds are in \(addedFile.path); they join and leave the lot as it changes")
    }
    if let overridesFile {
        app.logger.notice("The Team Lead's changes to the built-in agents and yours are in \(overridesFile.path); a changed agent comes back as it is now")
    }
    if addedFile != nil || overridesFile != nil {
        await team.watch(every: teamWatchInterval)
    }

    // Deploying the server from the app, through the folder it shares with
    // its machine, if it has one.
    let deploys = deploysGiven ?? (playersGiven == nil ? Deploys.fromEnvironment() : Deploys(directory: nil, builtFrom: nil))
    if let builtFrom = deploys.builtFrom {
        app.logger.notice("Built from commit \(builtFrom)")
    }
    if let directory = deploys.directory {
        if let problem = Deploys.problem(with: directory) {
            app.logger.warning("It can't be deployed from the app: \(problem)")
        } else {
            app.logger.notice("It can be deployed from the app, through \(directory.path)")
        }
    }

    app.lifecycle.use(EndSessionsOnShutdown(team: team, lot: lot, usage: usage, push: push, deviceTokens: deviceTokens))
    routes(
        app, team: team, lot: lot, usage: usage, models: models, avatars: avatarChoices, voice: voiceDirectory, push: push, uploads: uploads,
        deviceTokens: deviceTokens, deploys: deploys
    )
}

/// The cast: the built-in agents, the agents file's (see `Cast.file(in:)`)
/// and the added agents file's (see `Cast.addedFile(in:)`), with the
/// overrides (see `Cast.overridesFile(in:)`), each of which may not be
/// there. Says in the log who is on the lot, and warns about each
/// entry in either file that is a built-in agent, which is left out.
private func loadCast(logger: Logger) throws -> Cast.Layers {
    let environment = ProcessInfo.processInfo.environment
    let agentsFile = Cast.file(in: environment)
    let addedFile = Cast.addedFile(in: environment)
    let layers = try Cast.layers(in: environment, warn: { logger.warning("\($0)") })
    logger.notice("On the lot: \(layers.all.map(\.name).joined(separator: ", "))")
    logger.notice("Built in: \(layers.builtIn.map(\.name).joined(separator: ", "))")
    if !FileManager.default.fileExists(atPath: agentsFile.path) {
        logger.notice("There's no agents file at \(agentsFile.path), so only the built-in agents and the added ones are on the lot")
    } else {
        logger.notice("From the agents file \(agentsFile.path): \(layers.own.isEmpty ? "no agents" : layers.own.map(\.name).joined(separator: ", "))")
    }
    logger.notice("From the added agents file \(addedFile.path): \(layers.added.isEmpty ? "no agents" : layers.added.map(\.name).joined(separator: ", "))")
    if !layers.originals.isEmpty {
        let changed = layers.all.filter { layers.originals[$0.id] != nil }.map(\.name)
        logger.notice("Changed by the Team Lead, in \(Cast.overridesFile(in: environment).path): \(changed.joined(separator: ", "))")
    }
    return layers
}

/// When the server stops, ends the open event streams, so shutdown doesn't
/// wait on clients that are still listening, and stops each session,
/// watching the lot, the team and the device tokens, and sending notifications.
private struct EndSessionsOnShutdown: LifecycleHandler {
    let team: Team
    let lot: LotHub
    let usage: UsageHub
    let push: PushNotifier
    let deviceTokens: DeviceTokenGate?

    func shutdownAsync(_ application: Application) async {
        await deviceTokens?.stop()
        await team.stop()
        await lot.stop()
        await usage.stop()
        await push.stop()
        for session in await team.sessions {
            await session.hub.closeStreams()
            await session.backend.shutdown()
        }
    }
}

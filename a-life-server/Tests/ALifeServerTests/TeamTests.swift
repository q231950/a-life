import ALifeAPI
import ALifeClient
@testable import ALifeServer
import Vapor
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Agents joining and leaving the lot while the server runs: what the Team
/// Lead's add-agent and remove-agent write to the added agents file reaches
/// the sessions, the roster stream and the front ends, with no restart.
@MainActor
final class TeamTests: XCTestCase {
    private var app: Application!
    private var baseURL: URL!
    private var addedFile: URL!
    private var overridesFile: URL!
    /// The characters' homes.
    private var homes: AgentHomes!
    /// What the commands see: the files, and no agents file of the person's.
    private var environment: [String: String]!

    private let plumber = """
        id: plumber
        name: Plumber
        color: "#2266AA"
        role: |
          You are the Plumber, a character in a*life, a little life sim.
        helper:
          name: wrench
          tools: [Read]
          description: Fixes pipes.
          prompt: You are the Plumber's wrench.
        """

    override func setUp() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        addedFile = directory.appendingPathComponent("added-agents.yaml")
        overridesFile = directory.appendingPathComponent("agent-overrides.yaml")
        homes = AgentHomes(directory: directory.appendingPathComponent("homes", isDirectory: true))
        environment = [
            "ALIFE_AGENTS_FILE": directory.appendingPathComponent("agents.yaml").path,
            "ALIFE_ADDED_AGENTS_FILE": addedFile.path,
            "ALIFE_AGENT_OVERRIDES_FILE": overridesFile.path,
            "ALIFE_HOMES_DIR": homes.directory.path,
        ]
        // Arguments of its own, rather than `.testing`'s, which some test
        // runners leave the test bundle in, for Vapor to take as a command.
        app = try await Application.make(Environment(name: "testing", arguments: ["vapor"]))
        try await configure(
            app, players: .dummies(step: .milliseconds(20)), cast: [.birdwatcher, .builder],
            addedAgentsFile: addedFile, agentOverridesFile: overridesFile, homesDirectory: homes.directory, teamWatchInterval: .milliseconds(25)
        )
        app.http.server.configuration.hostname = "127.0.0.1"
        app.http.server.configuration.port = 0 // any free port
        try await app.startup()
        let port = try XCTUnwrap(app.http.server.shared.localAddress?.port)
        baseURL = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)"))
    }

    override func tearDown() async throws {
        try await app.asyncShutdown()
    }

    private func makeClient() -> ALifeServerClient {
        ALifeServerClient(baseURL: baseURL, urlSession: URLSession(configuration: .ephemeral))
    }

    private func wait(
        for description: String, file: StaticString = #filePath, line: UInt = #line, until condition: () async -> Bool
    ) async {
        for _ in 0..<400 {
            if await condition() { return }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTFail("timed out waiting for \(description)", file: file, line: line)
    }

    func testAnAgentTheTeamLeadAddsJoinsTheLotAtOnceAndLeavesItWhenTakenAway() async throws {
        let client = makeClient()
        var rosters: [Roster] = []
        let following = Task { @MainActor in
            for try await roster in try await client.rosterChanges() { rosters.append(roster) }
        }
        defer { following.cancel() }

        // The first roster is who is there, at revision 1.
        await wait(for: "the first roster") { !rosters.isEmpty }
        XCTAssertEqual(rosters.last, Roster(revision: 1, sessions: ["birdwatcher", "builder"]))
        var sessions = try await client.sessions()
        XCTAssertEqual(sessions.map(\.id), ["birdwatcher", "builder"])

        // The recruiter's command only writes the file.
        XCTAssertTrue(AddAgent.run(entry: plumber, environment: environment).added)
        await wait(for: "the Plumber to join") { rosters.last?.sessions == ["birdwatcher", "builder", "plumber"] }
        XCTAssertEqual(rosters.last?.revision, 2)
        let initial = try await client.initialState()
        XCTAssertEqual(initial.sessions.map(\.id), ["birdwatcher", "builder", "plumber"])
        XCTAssertEqual(initial.sessions.last?.name, "Plumber")
        XCTAssertEqual(initial.sessions.last?.color, "#2266AA")
        sessions = try await client.sessions()
        XCTAssertEqual(sessions.map(\.name), ["Birdwatcher", "Builder", "Plumber"])

        // The new character is a session like any other: it has begun its
        // conversation, its events stream, and it takes messages.
        let state = try await client.state(of: "plumber")
        XCTAssertNotNil(state.conversationID)
        try await client.sendMessage("Fix the sink", to: "plumber")
        await wait(for: "the Plumber to answer") {
            ((try? await client.state(of: "plumber"))?.messages.contains { $0.speaker == "Plumber" }) == true
        }

        // Taking it away ends its session, and every other session carries on.
        XCTAssertTrue(RemoveAgent.run(id: "plumber", confirmed: true, environment: environment).succeeded)
        await wait(for: "the Plumber to leave") { rosters.last?.sessions == ["birdwatcher", "builder"] }
        XCTAssertEqual(rosters.last?.revision, 3)
        do {
            _ = try await client.state(of: "plumber")
            XCTFail("the Plumber is still there")
        } catch ALifeClientError.server(status: 404, reason: _) {
        }
        sessions = try await client.sessions()
        XCTAssertEqual(sessions.map(\.id), ["birdwatcher", "builder"])
        try await client.sendMessage("Hello", to: "builder")

        // It can join again, as a fresh session.
        XCTAssertTrue(AddAgent.run(entry: plumber, environment: environment).added)
        await wait(for: "the Plumber to join again") { rosters.last?.sessions.last == "plumber" }
        let fresh = try await client.state(of: "plumber")
        XCTAssertEqual(fresh.messages, [])
    }

    // MARK: Their homes

    /// The departed homes, by name.
    private func departedHomes() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: homes.departed.path)) ?? []).sorted()
    }

    func testAnAgentTakenAwayHasItsHomeMovedToDeparted() async throws {
        let client = makeClient()
        XCTAssertTrue(AddAgent.run(entry: plumber, environment: environment).added)
        await wait(for: "the Plumber to join") { ((try? await client.sessions())?.map(\.id)) == ["birdwatcher", "builder", "plumber"] }
        XCTAssertTrue(homes.hasHome(for: "plumber"))
        let note = homes.folder(for: "plumber").appendingPathComponent("notes/sinks.md")
        try "The kitchen sink drips.\n".write(to: note, atomically: true, encoding: .utf8)

        // The command says where the home goes, and the server moves it.
        let removed = RemoveAgent.run(id: "plumber", confirmed: true, environment: environment)
        XCTAssertTrue(removed.succeeded)
        XCTAssertTrue(removed.said.contains(homes.folder(for: "plumber").path), removed.said)
        XCTAssertTrue(removed.said.contains(homes.departed.appendingPathComponent("plumber-").path), removed.said)
        await wait(for: "the Plumber's home to go") { !self.homes.hasHome(for: "plumber") }
        let departed = departedHomes()
        XCTAssertEqual(departed.count, 1)
        let moved = try XCTUnwrap(departed.first)
        XCTAssertTrue(moved.hasPrefix("plumber-"), moved)
        XCTAssertEqual(
            try String(contentsOf: homes.departed.appendingPathComponent("\(moved)/notes/sinks.md"), encoding: .utf8),
            "The kitchen sink drips.\n"
        )

        // The built-in agents' homes stay where they are.
        XCTAssertTrue(homes.hasHome(for: "birdwatcher"))
        XCTAssertTrue(homes.hasHome(for: "builder"))

        // Added again, it starts with an empty home, and taken away again,
        // its second home doesn't go over its first.
        XCTAssertTrue(AddAgent.run(entry: plumber, environment: environment).added)
        await wait(for: "the Plumber to join again") { self.homes.hasHome(for: "plumber") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: note.path))
        XCTAssertTrue(RemoveAgent.run(id: "plumber", confirmed: true, environment: environment).succeeded)
        await wait(for: "the Plumber's second home to go") { self.departedHomes().count == 2 }
        XCTAssertFalse(homes.hasHome(for: "plumber"))
        XCTAssertTrue(departedHomes().contains(moved))
    }

    func testAnAddedAgentThatIsChangedKeepsItsHome() async throws {
        let client = makeClient()
        XCTAssertTrue(AddAgent.run(entry: plumber, environment: environment).added)
        await wait(for: "the Plumber to join") { ((try? await client.sessions())?.map(\.id)) == ["birdwatcher", "builder", "plumber"] }
        let note = homes.folder(for: "plumber").appendingPathComponent("notes/sinks.md")
        try "The kitchen sink drips.\n".write(to: note, atomically: true, encoding: .utf8)

        // Edited by hand, it leaves and joins again as it is now, and
        // hasn't left for good.
        let text = try String(contentsOf: addedFile, encoding: .utf8)
        try text.replacingOccurrences(of: "#2266AA", with: "#AA6622").write(to: addedFile, atomically: true, encoding: .utf8)
        await wait(for: "the Plumber in its new colour") {
            ((try? await client.initialState())?.sessions.last?.color) == "#AA6622"
        }
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "The kitchen sink drips.\n")
        XCTAssertEqual(departedHomes(), [])
    }

    func testAnAgentTheTeamLeadChangesComesBackAsItIsNowAndNobodyElseIsMadeAgain() async throws {
        let client = makeClient()
        await wait(for: "everyone to start") {
            let birdwatcher = try? await client.state(of: "birdwatcher")
            let builder = try? await client.state(of: "builder")
            return birdwatcher?.conversationID != nil && builder?.conversationID != nil
        }
        let birdwatcher = try await client.state(of: "birdwatcher").conversationID
        let builder = try await client.state(of: "builder").conversationID
        let note = homes.folder(for: "builder").appendingPathComponent("notes/bricks.md")
        try "Red bricks.\n".write(to: note, atomically: true, encoding: .utf8)

        // The recruiter's command only writes the overrides file, never
        // the built-in agents.
        let changed = EditAgent.run(id: "builder", entry: "color: \"#123456\"\n", confirmed: true, environment: environment)
        XCTAssertTrue(changed.succeeded, changed.said)
        await wait(for: "the Builder in its new colour") {
            ((try? await client.initialState())?.sessions.first(where: { $0.id == "builder" })?.color) == "#123456"
        }
        // Its conversation starts over and its home stays, and nobody
        // else's session is made again.
        let newBuilder = try await client.state(of: "builder").conversationID
        XCTAssertNotEqual(newBuilder, builder)
        let sameBirdwatcher = try await client.state(of: "birdwatcher").conversationID
        XCTAssertEqual(sameBirdwatcher, birdwatcher)
        let sessions = try await client.sessions()
        XCTAssertEqual(sessions.map(\.id), ["birdwatcher", "builder"])
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "Red bricks.\n")
        XCTAssertEqual(departedHomes(), [])

        // Put back, it is as the server has it again.
        XCTAssertTrue(ResetAgent.run(id: "builder", fields: [], confirmed: true, environment: environment).succeeded)
        await wait(for: "the Builder in its own colour") {
            ((try? await client.initialState())?.sessions.first(where: { $0.id == "builder" })?.color) == Character.builder.color
        }
    }

    func testOnlyAnAddedAgentIsSeenLeavingForGood() async throws {
        let painter = Character(
            id: "painter", name: "Painter", color: "#3366CC", avatar: nil, changesThings: Character.birdwatcher.changesThings,
            permissionMode: Character.birdwatcher.permissionMode, model: nil, workspace: Character.birdwatcher.workspace,
            about: nil, role: "You are the Painter.", helper: Character.birdwatcher.helper
        )
        let repainted = Character(
            id: painter.id, name: painter.name, color: "#CC6633", avatar: nil, changesThings: painter.changesThings,
            permissionMode: painter.permissionMode, model: nil, workspace: painter.workspace, about: nil, role: painter.role,
            helper: painter.helper
        )
        let layers = Cast.Layers(builtIn: [.birdwatcher], own: [.builder], added: [painter])
        let left = Seen()
        let departed = Seen()
        let team = Team(
            sessions: layers.all.map { Self.session(for: $0) }, cast: layers, addedFile: nil,
            make: { Self.session(for: $0) },
            left: { await left.add($0.id) },
            departed: { await departed.add($0.id) }
        )

        // Changed, the added agent is made again, and hasn't departed.
        await team.reconcile(to: [.birdwatcher, .builder, repainted])
        var leftIDs = await left.ids
        var departedIDs = await departed.ids
        XCTAssertEqual(leftIDs, ["painter"])
        XCTAssertEqual(departedIDs, [])

        // Gone, only the added agent has departed: the built-in agent and
        // the agents file's leave no home behind to move.
        await team.reconcile(to: [])
        leftIDs = await left.ids
        departedIDs = await departed.ids
        XCTAssertEqual(leftIDs.sorted(), ["birdwatcher", "builder", "painter", "painter"])
        XCTAssertEqual(departedIDs, ["painter"])
    }

    /// A session of `character`, played by a dummy.
    private nonisolated static func session(for character: Character) -> HostedSession {
        let hub = SessionHub(id: character.id, name: character.name, color: character.color)
        return HostedSession(id: character.id, hub: hub, backend: DummyCharacter(character, hub: hub, step: .milliseconds(20)))
    }

    func testAFileThatIsWrongLeavesTheLotAsItIsUntilItIsPutRight() async throws {
        let client = makeClient()
        try "agents:\n  - id: plumber\n".write(to: addedFile, atomically: true, encoding: .utf8)
        try await Task.sleep(nanoseconds: 300_000_000)
        var sessions = try await client.sessions()
        XCTAssertEqual(sessions.map(\.id), ["birdwatcher", "builder"])

        XCTAssertTrue(AddAgent.run(entry: plumber, environment: environment).added == false, "added to a wrong file")
        try "agents:\n".write(to: addedFile, atomically: true, encoding: .utf8)
        XCTAssertTrue(AddAgent.run(entry: plumber, environment: environment).added)
        await wait(for: "the Plumber to join") { ((try? await client.sessions())?.count) == 3 }
        sessions = try await client.sessions()
        XCTAssertEqual(sessions.map(\.id), ["birdwatcher", "builder", "plumber"])
    }

    func testABuiltInAgentInTheAddedFileDoesntJoinTwice() async throws {
        let client = makeClient()
        // The cast here is Birdwatcher and Builder, which are "built in" to
        // this server, so an agent with the Builder's id is ignored.
        try "agents:\n  - id: builder\n    name: Other Builder\n    role: You build.\n    helper: {name: brick, tools: [Read], description: Builds., prompt: Build.}\n"
            .write(to: addedFile, atomically: true, encoding: .utf8)
        try await Task.sleep(nanoseconds: 300_000_000)
        let sessions = try await client.sessions()
        XCTAssertEqual(sessions.map(\.name), ["Birdwatcher", "Builder"])
    }

    func testAFrontEndFollowingTheServerSeesAnAgentAppearAndDisappear() async throws {
        let server = ServerConnection(serverURLStore: InMemoryServerURLStore(baseURL), urlSession: URLSession(configuration: .ephemeral))
        server.connect()
        defer { server.disconnect() }
        await wait(for: "live") { server.phase == .live && server.sessions.allSatisfy { $0.state.conversationID != nil } }
        XCTAssertEqual(server.sessions.map(\.id), ["birdwatcher", "builder"])
        let birdwatcher = try XCTUnwrap(server.session("birdwatcher"))

        XCTAssertTrue(AddAgent.run(entry: plumber, environment: environment).added)
        await wait(for: "the Plumber to appear") { server.session("plumber")?.state.conversationID != nil }
        XCTAssertEqual(server.sessions.map(\.id), ["birdwatcher", "builder", "plumber"])
        XCTAssertEqual(server.session("plumber")?.name, "Plumber")
        // The sessions that were there are the same ones, still followed.
        XCTAssertTrue(server.session("birdwatcher") === birdwatcher)
        await birdwatcher.send("Look for snails")
        await wait(for: "the Birdwatcher to answer") { birdwatcher.stopReason == .endTurn }
        let plumber = try XCTUnwrap(server.session("plumber"))
        await plumber.send("Fix the sink")
        await wait(for: "the Plumber to answer") { plumber.stopReason == .endTurn }

        XCTAssertTrue(RemoveAgent.run(id: "plumber", confirmed: true, environment: environment).succeeded)
        await wait(for: "the Plumber to go") { server.session("plumber") == nil }
        XCTAssertEqual(server.sessions.map(\.id), ["birdwatcher", "builder"])
        XCTAssertEqual(server.phase, .live)
    }
}


/// The ids a team's callbacks heard about, in order.
private actor Seen {
    private(set) var ids: [String] = []

    func add(_ id: String) {
        ids.append(id)
    }
}

import ALifeClient
@testable import ALifeServer
import Vapor
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// `GET /v1/agents`: who is on the lot in brief, and what each is for.
final class AgentsTests: XCTestCase {
    private var app: Application!
    private var base: URL!

    override func setUp() async throws {
        app = try await Application.make(Environment(name: "testing", arguments: ["vapor"]))
        try await configure(
            app, players: .dummies(step: .milliseconds(20)),
            cast: [.birdwatcher, .builder, .engineer]
        )
        app.http.server.configuration.hostname = "127.0.0.1"
        app.http.server.configuration.port = 0
        try await app.startup()
        let port = try XCTUnwrap(app.http.server.shared.localAddress?.port)
        base = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)"))
    }

    override func tearDown() async throws {
        try await app.asyncShutdown()
    }

    private func get<Value: Decodable>(_ path: String, as type: Value.Type) async throws -> Value {
        let (data, response) = try await URLSession(configuration: .ephemeral).data(from: base.appendingPathComponent(path))
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        return try JSONDecoder().decode(Value.self, from: data)
    }

    func testEveryCharacterIsListedInTheOrderOfTheSessionsWithoutItsConversation() async throws {
        let agents = try await get("v1/agents", as: [AgentSummary].self)
        XCTAssertEqual(agents.map(\.id), ["birdwatcher", "builder", "engineer"])
        XCTAssertEqual(agents.map(\.name), ["Birdwatcher", "Builder", "a*life Engineer"])
        XCTAssertEqual(agents.map(\.color), ["#D9594D", "#F2A633", "#8050C8"])
        XCTAssertTrue(agents.allSatisfy { $0.status == .idle && $0.approvals == 0 && $0.subagents == 0 && !$0.isWaitingForYou })
        XCTAssertTrue(agents.allSatisfy { $0.conversationID != nil })

        // The same characters as the sessions, in the same order.
        let sessions = try await get("v1/sessions", as: [SessionState].self)
        XCTAssertEqual(agents.map(\.id), sessions.map(\.id))

        // No conversation in it: it is small.
        let (data, _) = try await URLSession(configuration: .ephemeral).data(from: base.appendingPathComponent("v1/agents"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertTrue(json.allSatisfy { $0["conversation"] == nil && $0["messages"] == nil })
    }

    func testWhatEachIsForComesFromTheAgentsFileAndTheSessionsToo() async throws {
        let agents = try await get("v1/agents", as: [AgentSummary].self)
        XCTAssertNil(agents[0].about) // the Birdwatcher's entry has none
        XCTAssertEqual(agents[1].about, "Builds, changes and pulls down buildings on the lot")
        XCTAssertEqual(agents[2].about, Character.engineer.about)
        let sessions = try await get("v1/sessions", as: [SessionState].self)
        XCTAssertEqual(sessions.map(\.about), agents.map(\.about))
        let one = try await get("v1/sessions/builder", as: SessionState.self)
        XCTAssertEqual(one.about, "Builds, changes and pulls down buildings on the lot")
        // And in `GET /v1/init`.
        let initial = try await get("v1/init", as: InitialState.self)
        XCTAssertEqual(initial.sessions.map(\.about), agents.map(\.about))
    }

    func testItFollowsWhatTheCharactersDo() async throws {
        let client = ALifeServerClient(baseURL: base, urlSession: URLSession(configuration: .ephemeral))
        try await client.sendMessage("Build a shed", to: "builder")
        // The Builder asks before it acts.
        var waiting: AgentSummary?
        for _ in 0..<300 {
            waiting = try await get("v1/agents", as: [AgentSummary].self).first { $0.id == "builder" }
            if waiting?.isWaitingForYou == true { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(waiting?.isWaitingForYou, true)
        XCTAssertEqual(waiting?.approvals, 1)
        XCTAssertEqual(waiting?.stopReason, .requiresAction)
        XCTAssertGreaterThan(waiting?.lastSeq ?? 0, 0)

        // The others carry on as they were.
        let agents = try await get("v1/agents", as: [AgentSummary].self)
        XCTAssertEqual(agents.first { $0.id == "engineer" }?.approvals, 0)
    }
}

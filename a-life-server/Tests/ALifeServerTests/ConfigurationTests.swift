import ALifeClient
@testable import ALifeServer
import Vapor
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// `GET /v1/agents/{id}/configuration`: how a character is set up, as the
/// CLI is started for it.
final class ConfigurationTests: XCTestCase {
    private func make(_ character: Character) async -> (ClaudeCharacter, FakeClaudeCode) {
        let hub = SessionHub(id: character.id, name: character.name, model: character.model, fileModel: character.model)
        let claudeCode = FakeClaudeCode()
        let backend = ClaudeCharacter(character, hub: hub, claudeCode: claudeCode, logger: Logger(label: "test"), model: character.model)
        await backend.reset()
        return (backend, claudeCode)
    }

    private func value(after flag: String, in arguments: [String]) -> String? {
        arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }

    func testEachShippedCharactersConfigurationIsWhatItsCLIIsStartedWith() async throws {
        for character in shippedCast {
            let (backend, claudeCode) = await make(character)
            try await backend.handleMessage("Hello")
            let arguments = try XCTUnwrap(claudeCode.launches.first, character.name)

            let configuration = await backend.configuration(origin: .builtIn)
            XCTAssertEqual(configuration.id, character.id)
            XCTAssertEqual(configuration.name, character.name)
            XCTAssertEqual(configuration.about, character.about)
            XCTAssertEqual(configuration.source, .builtIn)
            XCTAssertEqual(configuration.role, value(after: "--append-system-prompt", in: arguments), character.name)
            XCTAssertEqual(configuration.role, character.role)
            XCTAssertEqual(configuration.permissionMode, value(after: "--permission-mode", in: arguments))
            XCTAssertEqual(configuration.model?.rawValue, value(after: "--model", in: arguments))
            XCTAssertEqual(configuration.fileModel, character.model)
            XCTAssertEqual(configuration.helper.name, character.helper.name)
            XCTAssertEqual(configuration.helper.description, character.helper.description)
            XCTAssertEqual(configuration.helper.prompt, character.helper.prompt)
            XCTAssertEqual(configuration.helper.tools, character.helper.tools)
            XCTAssertEqual(configuration.helper.model, character.helper.model)
            XCTAssertNil(configuration.tools) // its session hasn't said yet
        }
    }

    func testTheWorkspaceIsTheCharactersOwn() async throws {
        let (builder, _) = await make(.builder)
        let lot = await builder.configuration(origin: .builtIn).workspace
        XCTAssertEqual(lot.kind, .lot)
        let (engineer, _) = await make(.engineer)
        let aLife = await engineer.configuration(origin: .builtIn).workspace
        XCTAssertEqual(aLife.kind, .aLife)
    }

    func testTheToolsAreTheOnesItsSessionSaysItHas() async throws {
        let (builder, claudeCode) = await make(.builder)
        try await builder.handleMessage("Hello")
        let cli = try XCTUnwrap(claudeCode.clis.first)
        cli.say(#"{"type":"system","subtype":"init","session_id":"session-1","tools":["Agent","Bash","Read","Write"]}"#)
        for _ in 0..<300 {
            if await builder.configuration(origin: .builtIn).tools != nil { break }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        let tools = await builder.configuration(origin: .builtIn).tools
        XCTAssertEqual(tools, ["Agent", "Bash", "Read", "Write"])

        // Started over, it has none until it starts again.
        await builder.reset()
        let afterReset = await builder.configuration(origin: .builtIn).tools
        XCTAssertNil(afterReset)
    }

    func testTheRouteAnswersEachAgentWithItsSourceAndNotFoundForAStranger() async throws {
        let app = try await Application.make(Environment(name: "testing", arguments: ["vapor"]))
        try await configure(app, players: .dummies(step: .milliseconds(20)), cast: [.birdwatcher, .builder])
        app.http.server.configuration.hostname = "127.0.0.1"
        app.http.server.configuration.port = 0
        try await app.startup()
        let port = try XCTUnwrap(app.http.server.shared.localAddress?.port)
        let base = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)"))

        let (data, response) = try await URLSession(configuration: .ephemeral).data(from: base.appendingPathComponent("v1/agents/builder/configuration"))
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        let configuration = try JSONDecoder().decode(AgentConfiguration.self, from: data)
        XCTAssertEqual(configuration.id, "builder")
        XCTAssertEqual(configuration.role, Character.builder.role)
        XCTAssertEqual(configuration.helper.name, Character.builder.helper.name)

        let (_, missing) = try await URLSession(configuration: .ephemeral).data(from: base.appendingPathComponent("v1/agents/nobody/configuration"))
        XCTAssertEqual((missing as? HTTPURLResponse)?.statusCode, 404)
        try await app.asyncShutdown()
    }
}

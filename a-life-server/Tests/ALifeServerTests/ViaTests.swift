import ALifeClient
@testable import ALifeServer
import Vapor
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where a message came from, and the id its sender gave it: kept on the
/// message, told to the character, and never said twice.
final class ViaTests: XCTestCase {
    private let mishearing = "(From a*life: This came through Siri, spoken and transcribed, so a word may be misheard: go by what makes sense.)"

    // MARK: The character

    func testAMessageThroughSiriKeepsItsOriginAndTheCharacterIsToldItMayBeMisheard() async throws {
        let hub = SessionHub(id: "builder", name: "Builder")
        let claudeCode = FakeClaudeCode()
        let builder = ClaudeCharacter(.builder, hub: hub, claudeCode: claudeCode, logger: Logger(label: "test"))
        await builder.reset()

        let sent = try await builder.handleMessage("Build a cafe by the office", attachments: [], id: "11111111-1111-1111-1111-111111111111", via: .siri)

        let state = await hub.state
        XCTAssertEqual(sent, SentMessage(messageID: "11111111-1111-1111-1111-111111111111", conversationID: state.conversationID))
        let message = try XCTUnwrap(state.messages.first)
        XCTAssertEqual(message.id, "11111111-1111-1111-1111-111111111111")
        XCTAssertEqual(message.via, .siri)
        // Still yours: that is how it is told to the character, and how the
        // notifications and the narrator treat it.
        XCTAssertEqual(message.speaker, "You")
        XCTAssertEqual(message.kind, .user)
        XCTAssertEqual(message.shownSpeaker, "You, through Siri")

        let cli = try XCTUnwrap(claudeCode.clis.first)
        let content = try XCTUnwrap(cli.sent.last?["message"]?["content"]?.array)
        XCTAssertEqual(content, [["type": "text", "text": .string("\(mishearing)\n\nBuild a cafe by the office")]])
    }

    func testAMessageWithoutAnOriginIsAsBefore() async throws {
        let hub = SessionHub(id: "builder", name: "Builder")
        let claudeCode = FakeClaudeCode()
        let builder = ClaudeCharacter(.builder, hub: hub, claudeCode: claudeCode, logger: Logger(label: "test"))
        await builder.reset()

        let sent = try await builder.handleMessage("Build a cafe")

        let state = await hub.state
        let message = try XCTUnwrap(state.messages.first)
        XCTAssertNil(message.via)
        XCTAssertEqual(message.shownSpeaker, "You")
        XCTAssertEqual(sent.messageID, message.id) // the server made one
        XCTAssertNotNil(UUID(uuidString: message.id))
        XCTAssertEqual(claudeCode.clis.first?.sent.last?["message"]?["content"], "Build a cafe")
    }

    func testTheShareSheetIsShownButTheCharacterIsNotToldItMayBeMisheard() async throws {
        let hub = SessionHub(id: "builder", name: "Builder")
        let claudeCode = FakeClaudeCode()
        let builder = ClaudeCharacter(.builder, hub: hub, claudeCode: claudeCode, logger: Logger(label: "test"))
        await builder.reset()

        try await builder.handleMessage("Look at this", attachments: [], id: nil, via: .share)

        let state = await hub.state
        let message = try XCTUnwrap(state.messages.first)
        XCTAssertEqual(message.via, .share)
        XCTAssertEqual(message.shownSpeaker, "You, through the share sheet")
        XCTAssertEqual(claudeCode.clis.first?.sent.last?["message"]?["content"], "Look at this")
    }

    func testTheSameIdAgainSaysNothingAndAnswersTheSame() async throws {
        let hub = SessionHub(id: "builder", name: "Builder")
        let claudeCode = FakeClaudeCode()
        let builder = ClaudeCharacter(.builder, hub: hub, claudeCode: claudeCode, logger: Logger(label: "test"))
        await builder.reset()

        let first = try await builder.handleMessage("Build a cafe", attachments: [], id: "same", via: .siri)
        let sentSoFar = try XCTUnwrap(claudeCode.clis.first).sent.count
        let second = try await builder.handleMessage("Build a cafe", attachments: [], id: "same", via: .siri)

        XCTAssertEqual(second, first)
        let state = await hub.state
        XCTAssertEqual(state.messages.map(\.id), ["same"])
        XCTAssertEqual(try XCTUnwrap(claudeCode.clis.first).sent.count, sentSoFar)

        // Another id is another message.
        try await builder.handleMessage("And a pond", attachments: [], id: "other", via: nil)
        let later = await hub.state
        XCTAssertEqual(later.messages.map(\.id), ["same", "other"])
    }

    func testFilesWithNoTextMakeNoMessageToCarryAnId() async throws {
        let hub = SessionHub(id: "builder", name: "Builder")
        let builder = ClaudeCharacter(.builder, hub: hub, claudeCode: FakeClaudeCode(), logger: Logger(label: "test"))
        await builder.reset()
        let sent = try await builder.handleMessage("", attachments: [], id: "unused", via: .siri)
        XCTAssertNil(sent.messageID)
        XCTAssertNotNil(sent.conversationID)
        let state = await hub.state
        XCTAssertTrue(state.messages.isEmpty)
    }

    // MARK: The routes, with the dummies

    private func withServer(_ body: (ALifeServerClient, URL) async throws -> Void) async throws {
        let app = try await Application.make(Environment(name: "testing", arguments: ["vapor"]))
        do {
            try await configure(app, players: .dummies(step: .milliseconds(20)), cast: [.birdwatcher])
            app.http.server.configuration.hostname = "127.0.0.1"
            app.http.server.configuration.port = 0
            try await app.startup()
            let port = try XCTUnwrap(app.http.server.shared.localAddress?.port)
            let base = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)"))
            try await body(ALifeServerClient(baseURL: base, urlSession: URLSession(configuration: .ephemeral)), base)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    func testTheRouteKeepsTheOriginAndTheIdAndAnswersWithThem() async throws {
        try await withServer { client, _ in
            let id = UUID().uuidString
            let sent = try await client.sendMessage("Look for snails", id: id, via: .siri, to: "birdwatcher")
            let state = try await client.state(of: "birdwatcher")
            XCTAssertEqual(sent, SentMessage(messageID: id, conversationID: state.conversationID))
            let message = try XCTUnwrap(state.messages.first)
            XCTAssertEqual(message.id, id)
            XCTAssertEqual(message.via, .siri)
            XCTAssertEqual(message.shownSpeaker, "You, through Siri")

            // The same id again adds nothing, and is answered the same.
            let again = try await client.sendMessage("Look for snails", id: id, via: .siri, to: "birdwatcher")
            XCTAssertEqual(again, sent)
            let after = try await client.state(of: "birdwatcher")
            XCTAssertEqual(after.messages.filter { $0.kind == .user }.count, 1)
        }
    }

    func testAMessageWithoutAnIdOrAnOriginIsAsBeforeAndTheAnswerSaysWhichItIs() async throws {
        try await withServer { client, base in
            var request = URLRequest(url: base.appendingPathComponent("v1/sessions/birdwatcher/messages"))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(#"{"text":"Look for snails"}"#.utf8)
            let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 202)
            let state = try await client.state(of: "birdwatcher")
            let message = try XCTUnwrap(state.messages.first)
            XCTAssertNil(message.via)
            XCTAssertEqual(try JSONDecoder().decode(SentMessage.self, from: data), SentMessage(messageID: message.id, conversationID: state.conversationID))
            // An origin left out of the snapshot's JSON, too.
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(message)) as? [String: Any])
            XCTAssertNil(json["via"])
        }
    }

    func testAnOriginThisVersionDoesntKnowIsKeptAsUnknown() async throws {
        try await withServer { client, base in
            var request = URLRequest(url: base.appendingPathComponent("v1/sessions/birdwatcher/messages"))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(#"{"text":"Look for snails","via":"carrier-pigeon"}"#.utf8)
            let (_, response) = try await URLSession(configuration: .ephemeral).data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 202)
            let state = try await client.state(of: "birdwatcher")
            let message = try XCTUnwrap(state.messages.first)
            XCTAssertEqual(message.via, .unknown)
            XCTAssertEqual(message.shownSpeaker, "You")
        }
    }
}

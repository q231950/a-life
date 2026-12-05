import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ALifeClient

/// The whole of sending a task, against the stubbed server.
final class ErrandSenderTests: XCTestCase {
    private let stub = URL(string: "https://stub.invalid")!
    private let at = Date(timeIntervalSince1970: 1_800_000_000)

    /// A clock that stands still at `at`.
    private var clock: @Sendable () -> Date {
        let fixed = at
        return { fixed }
    }
    private let builder = LotAgent(id: "builder", name: "Builder", color: "#F2A633")

    private func sender(
        url: URL? = URL(string: "https://stub.invalid"), tokens: InMemoryAccessTokenStore = InMemoryAccessTokenStore(),
        protocolClass: AnyClass = StubServer.self, ids: [String] = []
    ) -> ErrandSender {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [protocolClass]
        let queue = IDs(ids)
        return ErrandSender(
            serverURL: InMemoryServerURLStore(url), tokens: tokens, urlSession: URLSession(configuration: configuration),
            now: clock, makeID: { queue.next() }
        )
    }

    private final class IDs: @unchecked Sendable {
        private let lock = NSLock()
        private var ids: [String]
        init(_ ids: [String]) { self.ids = ids }
        func next() -> String { lock.withLock { ids.isEmpty ? UUID().uuidString : ids.removeFirst() } }
    }

    private var messagePosts: [StubServer.Recorded] {
        StubServer.requests.filter { $0.method == "POST" && $0.url.path.hasSuffix("/messages") }
    }

    private func file(_ name: String, size: Int = 4) -> PendingAttachment {
        PendingAttachment(filename: name, contentType: "text/plain", data: Data(repeating: 0x61, count: size))
    }

    func testSendsTheTaskThroughSiriWithAFreshIdAndSaysWhatWasSent() async throws {
        StubServer.reset()
        StubServer.answersWithSentMessage = true
        let errand = try await sender(ids: ["id-1"]).send(task: "  Build a cafe by the office \n", to: builder)

        XCTAssertEqual(errand.sessionID, "builder")
        XCTAssertEqual(errand.messageID, "id-1")
        XCTAssertEqual(errand.conversationID, "c-stub")
        XCTAssertEqual(errand.task, "Build a cafe by the office")
        XCTAssertEqual(errand.agentName, "Builder")
        XCTAssertEqual(errand.agentColor, "#F2A633")
        XCTAssertEqual(errand.sentAt, at)
        XCTAssertEqual(errand.id, "builder/c-stub/id-1")

        let post = try XCTUnwrap(messagePosts.first)
        XCTAssertEqual(post.url.path, "/v1/sessions/builder/messages")
        let sent = try JSONDecoder().decode(SendMessageRequest.self, from: XCTUnwrap(post.body))
        XCTAssertEqual(sent.text, "Build a cafe by the office")
        XCTAssertEqual(sent.id, "id-1")
        XCTAssertEqual(sent.via, .siri)
        XCTAssertTrue(sent.attachments.isEmpty)
    }

    func testSomethingTypedYourselfGoesWithNoOrigin() async throws {
        StubServer.reset()
        StubServer.answersWithSentMessage = true
        let errand = try await sender(ids: ["id-2"]).send(task: "And a pond", via: nil, to: builder)
        XCTAssertEqual(errand.messageID, "id-2")
        let post = try XCTUnwrap(messagePosts.first)
        let sent = try JSONDecoder().decode(SendMessageRequest.self, from: XCTUnwrap(post.body))
        XCTAssertNil(sent.via)
        XCTAssertEqual(sent.text, "And a pond")
        XCTAssertEqual(sent.id, "id-2")
    }

    func testEachSendHasAnIdOfItsOwn() async throws {
        StubServer.reset()
        StubServer.answersWithSentMessage = true
        let sender = sender()
        let first = try await sender.send(task: "One", to: builder)
        let second = try await sender.send(task: "One", to: builder)
        XCTAssertNotNil(first.messageID)
        XCTAssertNotEqual(first.messageID, second.messageID)
    }

    func testTheTokenGoesWithEveryRequest() async throws {
        StubServer.reset()
        StubServer.requiredToken = "s3cret"
        _ = try await sender(tokens: InMemoryAccessTokenStore([stub: "s3cret"])).send(task: "Hello", files: [file("a.txt")], to: builder)
        XCTAssertFalse(StubServer.requests.isEmpty)
        XCTAssertTrue(StubServer.requests.allSatisfy { $0.authorization == "Bearer s3cret" })
    }

    func testFilesAreUploadedFirstAndNamedInTheMessage() async throws {
        StubServer.reset()
        StubServer.answersWithSentMessage = true
        _ = try await sender().send(task: "Look at these", files: [file("a.txt"), file("b.txt")], to: builder)
        let posts = StubServer.requests.filter { $0.method == "POST" }
        XCTAssertEqual(posts.map(\.url.path), ["/v1/sessions/builder/uploads", "/v1/sessions/builder/uploads", "/v1/sessions/builder/messages"])
        XCTAssertEqual(posts.prefix(2).map { URLComponents(url: $0.url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value }, ["a.txt", "b.txt"])
        let sent = try JSONDecoder().decode(SendMessageRequest.self, from: XCTUnwrap(posts[2].body))
        XCTAssertEqual(sent.attachments.count, 2)
        XCTAssertTrue(sent.attachments.allSatisfy { $0.hasPrefix("upload-") })
    }

    func testAFailedUploadSendsNothing() async {
        StubServer.reset()
        StubServer.failPosts = (500, "Disk full")
        do {
            _ = try await sender().send(task: "Look", files: [file("a.txt")], to: builder)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? ErrandFailure, .server("Disk full"))
        }
        XCTAssertTrue(messagePosts.isEmpty)
    }

    func testAFileTheServerRefusesAsTooBigIsSaidSo() async {
        StubServer.reset()
        StubServer.failPosts = (413, "Too large")
        do {
            _ = try await sender().send(task: "Look", files: [file("film.mov")], to: builder)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? ErrandFailure, .tooBig("film.mov"))
        }
        XCTAssertTrue(messagePosts.isEmpty)
    }

    func testAFileOverFifteenMegabytesIsRefusedBeforeAnythingGoes() async {
        StubServer.reset()
        do {
            _ = try await sender().send(task: "Look", files: [file("small.txt"), file("film.mov", size: Upload.maxSize + 1)], to: builder)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? ErrandFailure, .tooBig("film.mov"))
        }
        XCTAssertTrue(StubServer.requests.isEmpty)
    }

    func testWhatTheServerSaysBecomesWhatToDo() async {
        for (status, expected) in [
            (409, ErrandFailure.waitingForYou("Builder")),
            (404, .notOnTheLot("Builder")),
            (401, .needsToken),
            (500, .server("Boom")),
        ] {
            StubServer.reset()
            StubServer.failPosts = (status, "Boom")
            do {
                _ = try await sender().send(task: "Hello", to: builder)
                XCTFail("expected a failure for \(status)")
            } catch {
                XCTAssertEqual(error as? ErrandFailure, expected, "\(status)")
            }
        }
    }

    func testAServerThatWantsATokenAndHasNoneIsToldSo() async {
        StubServer.reset()
        StubServer.requiredToken = "s3cret"
        do {
            _ = try await sender().send(task: "Hello", to: builder)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? ErrandFailure, .needsToken)
        }
    }

    func testAServerThatCantBeReachedIsUnreachable() async {
        for code in [URLError.Code.cannotConnectToHost, .timedOut, .notConnectedToInternet] {
            StubServer.reset()
            FailingProtocol.code = code
            do {
                _ = try await sender(protocolClass: FailingProtocol.self).send(task: "Hello", to: builder)
                XCTFail("expected a failure")
            } catch {
                XCTAssertEqual(error as? ErrandFailure, .unreachable, "\(code)")
            }
        }
    }

    func testWithoutAServerThereIsNothingToSendTo() async {
        StubServer.reset()
        do {
            _ = try await sender(url: nil).send(task: "Hello", to: builder)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? ErrandFailure, .noServer)
        }
        XCTAssertTrue(StubServer.requests.isEmpty)
    }

    func testNothingToSayIsNotSent() async {
        StubServer.reset()
        do {
            _ = try await sender().send(task: "  ", to: builder)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? ErrandFailure, .server("There's no task to send."))
        }
        XCTAssertTrue(StubServer.requests.isEmpty)
    }

    func testAnOlderServersEmptyAnswerStillGivesAnErrandFoundByItsText() async throws {
        StubServer.reset() // answers with nothing, as older servers did
        StubServer.push(EventEnvelope(seq: 1, event: .conversationStarted(conversationID: "b1")), to: "builder")
        // What the server made of it is its own, and the last of yours with these words is the one.
        StubServer.push(EventEnvelope(seq: 2, event: .message(Message(id: "older", kind: .user, speaker: "You", text: "Build a cafe"))), to: "builder")
        StubServer.push(EventEnvelope(seq: 3, event: .message(Message(id: "other", kind: .user, speaker: "You", text: "Something else"))), to: "builder")
        StubServer.push(EventEnvelope(seq: 4, event: .message(Message(id: "newer", kind: .user, speaker: "You", text: "Build a cafe"))), to: "builder")
        StubServer.push(EventEnvelope(seq: 5, event: .message(Message(id: "reply", kind: .agent, speaker: "Builder", text: "Build a cafe"))), to: "builder")

        let errand = try await sender().send(task: "Build a cafe", to: builder)
        XCTAssertEqual(errand.messageID, "newer")
        XCTAssertEqual(errand.conversationID, "b1")
        XCTAssertEqual(errand.task, "Build a cafe")
    }

    func testAnOlderServerWhoseMessageCantBeFoundStillGivesAnErrand() async throws {
        StubServer.reset()
        let errand = try await sender().send(task: "Build a cafe", to: builder)
        XCTAssertNil(errand.messageID)
        XCTAssertEqual(errand.sessionID, "builder")
        XCTAssertEqual(errand.id, "builder/-/-")
    }

    func testWhatToSay() {
        XCTAssertEqual(ErrandFailure.unreachable.localizedDescription, "Couldn't reach your a*life server. Is Tailscale on?")
        XCTAssertEqual(ErrandFailure.noServer.localizedDescription, "Set up your server in a*life first.")
        XCTAssertEqual(ErrandFailure.notOnTheLot("The Builder").localizedDescription, "The Builder isn't on the lot any more.")
        XCTAssertEqual(ErrandFailure.waitingForYou("The Builder").localizedDescription, "The Builder is waiting for you to answer a request first. Open a*life?")
        XCTAssertEqual(ErrandFailure.tooBig("film.mov").localizedDescription, "“film.mov” is too big: files can be 15 MB at most.")
        XCTAssertEqual(ErrandFailure.server("Nope").localizedDescription, "Nope")
    }

    func testAnErrandsTitleIsItsSummaryOrTheTaskInFewWords() {
        var errand = Errand(sessionID: "builder", task: "Please could you build a cafe next to the office", agentName: "Builder")
        XCTAssertEqual(errand.title, "Build a cafe next to the office")
        errand.summary = "Cafe by the office"
        XCTAssertEqual(errand.title, "Cafe by the office")
    }
}

import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ALifeClient

/// The access token, on the client and in `ServerConnection`, against the
/// stubbed server (see `StubServer.requiredToken`). The keychain store needs a
/// signed app, so it is tried by hand.
@MainActor
final class AccessTokenTests: XCTestCase {
    private let stub = URL(string: "https://stub.invalid")!

    private func makeConnection(
        url: URL? = URL(string: "https://stub.invalid"), tokens: InMemoryAccessTokenStore = InMemoryAccessTokenStore()
    ) -> ServerConnection {
        StubServer.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        return ServerConnection(
            serverURLStore: InMemoryServerURLStore(url),
            accessTokenStore: tokens,
            urlSession: URLSession(configuration: configuration),
            logSeenStore: InMemoryLogSeenStore()
        )
    }

    private func wait(
        for description: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        until condition: () -> Bool
    ) async {
        for _ in 0..<500 where !condition() {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(condition(), "timed out waiting for \(description)", file: file, line: line)
    }

    func testEveryRequestCarriesTheTokenWhenThereIsOne() async throws {
        let server = makeConnection(tokens: InMemoryAccessTokenStore([stub: "s3cret"]))
        StubServer.requiredToken = "s3cret"
        server.connect()
        await wait(for: "live") { server.phase == .live }
        let builder = try XCTUnwrap(server.session("builder"))
        await builder.send("Hello")
        XCTAssertNil(builder.lastError)
        _ = try await XCTUnwrap(server.serverClient).upload(Data("hi".utf8), filename: "a.txt", contentType: "text/plain", to: "builder")

        let requests = StubServer.requests
        // The streams (each session's, the lot's, the usage's and the roster's), the
        // init call, a message and an upload, all of them.
        XCTAssertTrue(requests.contains { $0.url.path == "/v1/init" })
        XCTAssertTrue(requests.contains { $0.url.path == "/v1/sessions/builder/events" })
        XCTAssertTrue(requests.contains { $0.url.path == "/v1/lot/events" })
        XCTAssertTrue(requests.contains { $0.url.path == "/v1/usage/events" })
        XCTAssertTrue(requests.contains { $0.url.path == "/v1/sessions/events" })
        XCTAssertTrue(requests.contains { $0.method == "POST" && $0.url.path == "/v1/sessions/builder/messages" })
        XCTAssertTrue(requests.contains { $0.method == "POST" && $0.url.path == "/v1/sessions/builder/uploads" })
        XCTAssertFalse(requests.isEmpty)
        XCTAssertTrue(requests.allSatisfy { $0.authorization == "Bearer s3cret" }, "\(requests.filter { $0.authorization != "Bearer s3cret" })")
        server.disconnect()
    }

    func testNoRequestCarriesAnythingWithoutOne() async throws {
        let server = makeConnection()
        server.connect()
        await wait(for: "live") { server.phase == .live }
        _ = try await XCTUnwrap(server.serverClient).upload(Data("hi".utf8), filename: "a.txt", contentType: "text/plain", to: "builder")
        XCTAssertFalse(StubServer.requests.isEmpty)
        XCTAssertTrue(StubServer.requests.allSatisfy { $0.authorization == nil })
        server.disconnect()
    }

    func testAnEmptyTokenIsNoToken() async throws {
        StubServer.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        let client = ALifeServerClient(baseURL: stub, token: "", urlSession: URLSession(configuration: configuration))
        _ = try await client.state(of: "builder")
        XCTAssertNil(StubServer.requests.last?.authorization)
    }

    func testTheVoiceModelIsFetchedWithTheTokenToo() async {
        let client = ALifeServerClient(baseURL: stub, token: "s3cret")
        let request = client.voiceModelRequest("voices/Sir Bramwell.safetensors")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer s3cret")
        XCTAssertEqual(request.url?.path, "/v1/voice/voices/Sir Bramwell.safetensors")
        XCTAssertNil(ALifeServerClient(baseURL: stub).voiceModelRequest("bundle.json").value(forHTTPHeaderField: "Authorization"))
    }

    func testAServerThatWantsATokenAndHasNoneNeedsOne() async throws {
        let server = makeConnection()
        StubServer.requiredToken = "s3cret"
        server.connect()
        await wait(for: "needing a token") { server.phase == .needsToken }
        XCTAssertNil(server.accessToken)
        await wait(for: "what /health says") { server.tokenRequired == true }

        // It doesn't go on trying with nothing new to try.
        let tries = StubServer.requests.filter { $0.url.path == "/v1/init" }.count
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertEqual(StubServer.requests.filter { $0.url.path == "/v1/init" }.count, tries)
        XCTAssertEqual(server.phase, .needsToken)
    }

    func testAWrongTokenNeedsTheRightOne() async throws {
        let server = makeConnection(tokens: InMemoryAccessTokenStore([stub: "wrong"]))
        StubServer.requiredToken = "s3cret"
        server.connect()
        await wait(for: "needing a token") { server.phase == .needsToken }
    }

    func testSettingTheTokenConnects() async throws {
        let tokens = InMemoryAccessTokenStore()
        let server = makeConnection(tokens: tokens)
        StubServer.requiredToken = "s3cret"
        server.connect()
        await wait(for: "needing a token") { server.phase == .needsToken }

        server.setAccessToken("  s3cret\n")
        XCTAssertEqual(server.accessToken, "s3cret")
        XCTAssertEqual(tokens.load(for: stub), "s3cret")
        await wait(for: "live") { server.phase == .live }
        XCTAssertEqual(server.sessions.map(\.id), ["gardener", "builder"])

        // Forgetting it needs it again.
        server.setAccessToken("")
        XCTAssertNil(server.accessToken)
        XCTAssertNil(tokens.load(for: stub))
        await wait(for: "needing a token again") { server.phase == .needsToken }
        server.disconnect()
    }

    func testTheServerSaysWhetherItWantsATokenWithoutOneBeingSet() async throws {
        let server = makeConnection()
        XCTAssertNil(server.tokenRequired)
        server.connect()
        await wait(for: "live") { server.phase == .live }
        await wait(for: "what /health says") { server.tokenRequired == false }
        server.disconnect()
    }

    func testEachServerHasATokenOfItsOwn() async throws {
        let other = URL(string: "https://other.invalid")!
        let tokens = InMemoryAccessTokenStore([stub: "one", other: "two"])
        let server = makeConnection(tokens: tokens)
        XCTAssertEqual(server.accessToken, "one")

        server.setServerURL("https://other.invalid")
        XCTAssertEqual(server.accessToken, "two")
        server.setServerURL("https://third.invalid")
        XCTAssertNil(server.accessToken)
        server.setAccessToken("three")
        XCTAssertEqual(tokens.load(for: URL(string: "https://third.invalid")!), "three")
        XCTAssertEqual(tokens.load(for: stub), "one")
        XCTAssertEqual(tokens.load(for: other), "two")
        server.disconnect()
    }

    func testTheTokenGoesWithTheRegistrationForNotificationsToo() async throws {
        let server = makeConnection(tokens: InMemoryAccessTokenStore([stub: "s3cret"]))
        StubServer.requiredToken = "s3cret"
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        let registration = PushRegistration(
            server: server, environment: .sandbox, bundleID: "dev.neoneon.alife",
            store: InMemoryPushRegistrationStore(), urlSession: URLSession(configuration: configuration)
        )
        await registration.setWanted(true)
        await registration.setDeviceToken(hex: String(repeating: "a1b2c3d4", count: 8))
        XCTAssertEqual(registration.status, .registered)
        let puts = StubServer.requests.filter { $0.method == "PUT" }
        XCTAssertFalse(puts.isEmpty)
        XCTAssertTrue(puts.allSatisfy { $0.authorization == "Bearer s3cret" })
    }
}

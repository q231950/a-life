import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ALifeClient

/// Stands in for a server's deploy routes: answers `GET /v1/deploy` and
/// `POST /v1/deploy` with what it is told, or fails as a server that is
/// down does.
final class DeployStub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _status: (code: Int, body: String) = (404, #"{"error":true,"reason":"Not Found"}"#)
    nonisolated(unsafe) private static var _post: (code: Int, body: String) = (404, #"{"error":true,"reason":"Not Found"}"#)
    nonisolated(unsafe) private static var _isDown = false
    nonisolated(unsafe) private static var _requests: [String] = []

    /// What `GET /v1/deploy` answers.
    static var status: (code: Int, body: String) {
        get { lock.withLock { _status } }
        set { lock.withLock { _status = newValue } }
    }
    /// What `POST /v1/deploy` answers.
    static var post: (code: Int, body: String) {
        get { lock.withLock { _post } }
        set { lock.withLock { _post = newValue } }
    }
    /// Whether it can't be reached, as while it restarts.
    static var isDown: Bool {
        get { lock.withLock { _isDown } }
        set { lock.withLock { _isDown = newValue } }
    }
    /// What was asked, as "GET /v1/deploy".
    static var requests: [String] { lock.withLock { _requests } }

    static func reset() {
        lock.withLock {
            _status = (404, #"{"error":true,"reason":"Not Found"}"#)
            _post = (404, #"{"error":true,"reason":"Not Found"}"#)
            _isDown = false
            _requests = []
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let method = request.httpMethod ?? "GET"
        let url = request.url!
        Self.lock.withLock { Self._requests.append("\(method) \(url.path)") }
        guard !Self.isDown else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let answer = method == "POST" ? Self.post : Self.status
        let response = HTTPURLResponse(url: url, statusCode: answer.code, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// Deploying the server from the app: the wire format, and `ServerDeploy`
/// against the stubbed server.
@MainActor
final class ServerDeployTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    private func makeDeploy(url: URL? = URL(string: "https://stub.invalid")) -> (ServerDeploy, ServerConnection) {
        DeployStub.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DeployStub.self]
        let server = ServerConnection(
            serverURLStore: InMemoryServerURLStore(url),
            urlSession: URLSession(configuration: configuration),
            logSeenStore: InMemoryLogSeenStore()
        )
        let fixed = now
        return (ServerDeploy(server: server, sleep: { _ in }, now: { fixed }), server)
    }

    // MARK: The wire format

    func testTheStatusIsReadAsTheServerWritesIt() throws {
        let json = #"""
        {"available":true,"built_from":"30cc68f","requested_at":1798000000,
         "last":{"state":"failed","started_at":1797990000,"finished_at":1797990060,"commit":"19c63ab","exit_code":1,
                 "message":"git couldn't put your local changes back.","log":["CONFLICT (content): Merge conflict in agents.yaml"]}}
        """#
        let status = try JSONDecoder().decode(DeployStatus.self, from: Data(json.utf8))
        XCTAssertEqual(status, DeployStatus(
            isAvailable: true,
            builtFrom: "30cc68f",
            requestedAt: now,
            last: DeployRun(
                state: .failed,
                startedAt: Date(timeIntervalSince1970: 1_797_990_000),
                finishedAt: Date(timeIntervalSince1970: 1_797_990_060),
                commit: "19c63ab",
                exitCode: 1,
                message: "git couldn't put your local changes back.",
                log: ["CONFLICT (content): Merge conflict in agents.yaml"]
            )
        ))
        XCTAssertEqual(try JSONDecoder().decode(DeployStatus.self, from: JSONEncoder().encode(status)), status)
    }

    func testWhatThisVersionDoesntKnowIsLeftOut() throws {
        let status = try JSONDecoder().decode(DeployStatus.self, from: Data(#"{"available":false,"unavailable_reason":"No folder","last":{"state":"exploding"},"new":1}"#.utf8))
        XCTAssertFalse(status.isAvailable)
        XCTAssertEqual(status.unavailableReason, "No folder")
        XCTAssertEqual(status.last?.state, .unknown)
        XCTAssertEqual(status.last?.log, [])
        XCTAssertNil(status.builtFrom)
    }

    func testWhatCountsAsUnderWay() {
        var status = DeployStatus(isAvailable: true, requestedAt: now)
        XCTAssertTrue(status.isUnderWay(at: now.addingTimeInterval(60)))
        // A request nobody picked up for long enough no longer counts.
        XCTAssertFalse(status.isUnderWay(at: now.addingTimeInterval(DeployStatus.requestGoesStaleAfter)))

        status = DeployStatus(isAvailable: true, last: DeployRun(state: .running, startedAt: now))
        XCTAssertTrue(status.isUnderWay(at: now.addingTimeInterval(600)))
        XCTAssertFalse(status.isUnderWay(at: now.addingTimeInterval(DeployStatus.runGoesStaleAfter)))

        status.last?.state = .finished
        XCTAssertFalse(status.isUnderWay(at: now))
    }

    // MARK: Following it

    func testWithoutAServerThereIsNothingToAsk() async {
        let (deploy, _) = makeDeploy(url: nil)
        await deploy.refresh()
        XCTAssertEqual(deploy.phase, .noServer)
        XCTAssertTrue(DeployStub.requests.isEmpty)
    }

    func testAServerFromBeforeDoesntOfferIt() async {
        let (deploy, _) = makeDeploy()
        await deploy.refresh()
        XCTAssertEqual(deploy.phase, .notOffered)
        XCTAssertNil(deploy.status)
        XCTAssertFalse(deploy.canDeploy)
    }

    func testAServerThatCantBeDeployedSaysWhy() async {
        let (deploy, _) = makeDeploy()
        DeployStub.status = (200, #"{"available":false,"unavailable_reason":"This server isn't set up to be deployed from the app.","built_from":"30cc68f"}"#)
        await deploy.refresh()
        XCTAssertEqual(deploy.phase, .known)
        XCTAssertEqual(deploy.status?.unavailableReason, "This server isn't set up to be deployed from the app.")
        XCTAssertEqual(deploy.status?.builtFrom, "30cc68f")
        XCTAssertFalse(deploy.canDeploy)
    }

    func testADeployFromAskingToFinishingThroughTheRestart() async {
        let (deploy, _) = makeDeploy()
        DeployStub.status = (200, #"{"available":true,"built_from":"19c63ab"}"#)
        await deploy.refresh()
        XCTAssertTrue(deploy.canDeploy)
        XCTAssertFalse(deploy.isUnderWay)

        DeployStub.post = (202, #"{"available":true,"built_from":"19c63ab","requested_at":1798000000}"#)
        await deploy.deploy()
        XCTAssertEqual(DeployStub.requests.last, "POST /v1/deploy")
        XCTAssertNil(deploy.refusal)
        XCTAssertTrue(deploy.isUnderWay)
        XCTAssertFalse(deploy.canDeploy)

        // The machine starts it.
        DeployStub.status = (200, #"{"available":true,"built_from":"19c63ab","last":{"state":"running","started_at":1798000002}}"#)
        await deploy.refresh()
        XCTAssertTrue(deploy.isUnderWay)
        XCTAssertFalse(deploy.isRestarting)

        // The server goes down as it is built again: what it last said stays.
        DeployStub.isDown = true
        await deploy.refresh()
        guard case .unreachable = deploy.phase else { return XCTFail("\(deploy.phase)") }
        XCTAssertEqual(deploy.status?.last?.state, .running)
        XCTAssertTrue(deploy.isRestarting)
        XCTAssertFalse(deploy.canDeploy)

        // It's back, on the new commit.
        DeployStub.isDown = false
        DeployStub.status = (200, #"{"available":true,"built_from":"30cc68f","last":{"state":"finished","started_at":1798000002,"finished_at":1798000500,"commit":"30cc68f","exit_code":0}}"#)
        await deploy.refresh()
        XCTAssertEqual(deploy.phase, .known)
        XCTAssertFalse(deploy.isUnderWay)
        XCTAssertFalse(deploy.isRestarting)
        XCTAssertEqual(deploy.status?.builtFrom, "30cc68f")
        XCTAssertTrue(deploy.canDeploy)
    }

    func testARefusalSaysWhy() async {
        let (deploy, _) = makeDeploy()
        DeployStub.status = (200, #"{"available":true,"last":{"state":"running","started_at":1798000000}}"#)
        DeployStub.post = (409, #"{"error":true,"reason":"A deploy is running already. Wait for it to finish."}"#)
        await deploy.deploy()
        XCTAssertEqual(deploy.refusal, "A deploy is running already. Wait for it to finish.")
        // It looked again, and sees the one running.
        XCTAssertEqual(DeployStub.requests, ["POST /v1/deploy", "GET /v1/deploy"])
        XCTAssertTrue(deploy.isUnderWay)
    }

    func testChangingServersForgetsTheOldOnesStatus() async {
        let (deploy, server) = makeDeploy()
        DeployStub.status = (200, #"{"available":true,"built_from":"19c63ab"}"#)
        await deploy.refresh()
        XCTAssertEqual(deploy.status?.builtFrom, "19c63ab")

        XCTAssertTrue(server.setServerURL("https://other.invalid"))
        DeployStub.isDown = true
        await deploy.refresh()
        XCTAssertNil(deploy.status)
        guard case .unreachable = deploy.phase else { return XCTFail("\(deploy.phase)") }
        server.disconnect()
    }

    func testFollowingAsksQuicklyWhileOneIsUnderWayAndStopsWhenCancelled() async {
        DeployStub.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DeployStub.self]
        let server = ServerConnection(
            serverURLStore: InMemoryServerURLStore(URL(string: "https://stub.invalid")),
            urlSession: URLSession(configuration: configuration),
            logSeenStore: InMemoryLogSeenStore()
        )
        DeployStub.status = (200, #"{"available":true,"requested_at":1798000000}"#)
        let pauses = PauseRecorder()
        let fixed = now
        let deploy = ServerDeploy(server: server, sleep: { pause in
            // The third pause ends it, as closing Settings would.
            if await pauses.record(pause) >= 3 { throw CancellationError() }
        }, now: { fixed })
        await deploy.follow()
        let recorded = await pauses.pauses
        XCTAssertEqual(recorded, [ServerDeploy.quickly, ServerDeploy.quickly, ServerDeploy.quickly])
        XCTAssertEqual(DeployStub.requests.count, 3)
    }
}

/// The pauses `ServerDeploy.follow()` took.
private actor PauseRecorder {
    private(set) var pauses: [Duration] = []

    /// Keeps `pause`, and says how many there have been.
    func record(_ pause: Duration) -> Int {
        pauses.append(pause)
        return pauses.count
    }
}

import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ALifeClient

/// A server that can't be reached: every request fails with `code`.
final class FailingProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var code = URLError.Code.cannotConnectToHost
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(Self.code)) }
    override func stopLoading() {}
}

/// Who is on the lot for Siri and Shortcuts, from the stubbed server.
final class AgentDirectoryTests: XCTestCase {
    private let stub = URL(string: "https://stub.invalid")!
    private let at = Date(timeIntervalSince1970: 1_800_000_000)

    /// A clock that stands still at `at`.
    private var clock: @Sendable () -> Date {
        let fixed = at
        return { fixed }
    }

    private func session(_ protocolClass: AnyClass = StubServer.self) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [protocolClass]
        return URLSession(configuration: configuration)
    }

    private func directory(
        url: URL? = URL(string: "https://stub.invalid"), tokens: InMemoryAccessTokenStore = InMemoryAccessTokenStore(),
        cache: InMemoryAgentCacheStore = InMemoryAgentCacheStore(), offline: Bool = false
    ) -> AgentDirectory {
        AgentDirectory(
            serverURL: InMemoryServerURLStore(url), tokens: tokens, cache: cache,
            urlSession: session(offline ? FailingProtocol.self : StubServer.self), now: clock
        )
    }

    func testTheLiveRosterInTheServersOrder() async {
        StubServer.reset()
        let listing = await directory().roster()
        XCTAssertEqual(listing.source, .live)
        XCTAssertTrue(listing.isLive)
        XCTAssertNil(listing.asOf)
        XCTAssertEqual(listing.agents.map(\.id), ["gardener", "builder"])
        XCTAssertEqual(listing.agents.map(\.name), ["Gardener", "Builder"])
        XCTAssertEqual(listing.agents.map(\.status), ["Free", "Free"])
        XCTAssertTrue(listing.agents.allSatisfy(\.isFree))
        // From the brief list, not every conversation.
        XCTAssertEqual(StubServer.requests.map(\.url.path), ["/v1/agents"])
    }

    func testAServerWithoutTheBriefListIsAskedForItsSessionsInstead() async {
        StubServer.reset()
        StubServer.hasAgents = false
        let listing = await directory().roster()
        XCTAssertEqual(listing.source, .live)
        XCTAssertEqual(listing.agents.map(\.id), ["gardener", "builder"])
        XCTAssertEqual(StubServer.requests.map(\.url.path), ["/v1/agents", "/v1/sessions"])
    }

    func testWhatEachIsForIsCarriedFromEitherList() async {
        for hasAgents in [true, false] {
            StubServer.reset()
            StubServer.hasAgents = hasAgents
            StubServer.roster = [
                SessionState(id: "builder", name: "Builder", about: "Builds, changes and pulls down buildings"),
                SessionState(id: "gardener", name: "Gardener"),
            ]
            let listing = await directory().roster()
            XCTAssertEqual(listing.agents.map(\.about), ["Builds, changes and pulls down buildings", nil], "\(hasAgents)")
        }
    }

    func testWhatItKnowsOfAnAgentIncludesWhatItIsFor() async {
        StubServer.reset()
        StubServer.roster = [SessionState(id: "builder", name: "Builder", about: "Builds")]
        let cache = InMemoryAgentCacheStore()
        _ = await directory(cache: cache).roster()
        StubServer.roster = []
        let left = await directory(cache: cache, offline: true).agent(withID: "builder")
        XCTAssertEqual(left?.agent.about, "Builds")
    }

    func testAnErrorThatIsNotANotFoundIsNotTriedAgain() async {
        StubServer.reset()
        StubServer.requiredToken = "s3cret"
        let listing = await directory().roster()
        XCTAssertEqual(listing.source, .none)
        XCTAssertEqual(StubServer.requests.map(\.url.path), ["/v1/agents"])
    }

    func testWhatEachCharacterIsDoing() async {
        StubServer.reset()
        StubServer.push(EventEnvelope(seq: 1, event: .conversationStarted(conversationID: "g1")), to: "gardener")
        StubServer.push(EventEnvelope(seq: 2, event: .statusChanged(.running, stopReason: nil)), to: "gardener")
        StubServer.push(EventEnvelope(seq: 3, event: .activityChanged("Edit")), to: "gardener")
        StubServer.push(EventEnvelope(seq: 1, event: .conversationStarted(conversationID: "b1")), to: "builder")
        StubServer.push(EventEnvelope(seq: 2, event: .approvalRequested(Approval(id: "p1", toolName: "bash", input: "ls"))), to: "builder")
        StubServer.push(EventEnvelope(seq: 3, event: .statusChanged(.idle, stopReason: .requiresAction)), to: "builder")
        let listing = await directory().roster()
        XCTAssertEqual(listing.agents.map(\.status), ["Working: Edit", "Waiting for you"])
        XCTAssertEqual(listing.agents.map(\.isFree), [false, false])
    }

    func testTheTokenGoesWithTheRequest() async {
        StubServer.reset()
        StubServer.requiredToken = "s3cret"
        let withToken = await directory(tokens: InMemoryAccessTokenStore([stub: "s3cret"])).roster()
        XCTAssertEqual(withToken.source, .live)
        XCTAssertEqual(StubServer.requests.last?.authorization, "Bearer s3cret")
        // Without it, the server says no, which is as good as out of reach: nothing known.
        let without = await directory().roster()
        XCTAssertEqual(without.source, .none)
    }

    func testUnreachableGivesWhatItSaidLastMarkedWithItsTime() async {
        StubServer.reset()
        let cache = InMemoryAgentCacheStore()
        _ = await directory(cache: cache).roster()
        let listing = await directory(cache: cache, offline: true).roster()
        XCTAssertEqual(listing.source, .cached)
        XCTAssertFalse(listing.isLive)
        XCTAssertEqual(listing.asOf, at)
        XCTAssertEqual(listing.agents.map(\.id), ["gardener", "builder"])
    }

    func testWithNoCacheAndNoServerThereIsNothing() async {
        StubServer.reset()
        let unreachable = await directory(offline: true).roster()
        XCTAssertEqual(unreachable, AgentListing(agents: [], asOf: nil, source: .none))
        let noServer = await directory(url: nil).roster()
        XCTAssertEqual(noServer, AgentListing(agents: [], asOf: nil, source: .none))
        XCTAssertTrue(StubServer.requests.isEmpty)
    }

    func testAnAgentWhoLeftIsStillFoundByIdButNotOnTheLot() async {
        StubServer.reset()
        let cache = InMemoryAgentCacheStore()
        _ = await directory(cache: cache).roster()
        StubServer.roster = [SessionState(id: "gardener", name: "Gardener")] // the Builder left

        let live = await directory(cache: cache).roster()
        XCTAssertEqual(live.agents.map(\.id), ["gardener"])
        let left = await directory(cache: cache).agent(withID: "builder")
        XCTAssertEqual(left?.agent.name, "Builder")
        XCTAssertEqual(left?.isOnTheLot, false)
        XCTAssertNil(left?.asOf)
        let here = await directory(cache: cache).agent(withID: "gardener")
        XCTAssertEqual(here?.isOnTheLot, true)

        // With the server away, the same: the Gardener as of when it said, the Builder gone.
        let offlineLeft = await directory(cache: cache, offline: true).agent(withID: "builder")
        XCTAssertEqual(offlineLeft?.isOnTheLot, false)
        XCTAssertEqual(offlineLeft?.asOf, at)
        let offlineHere = await directory(cache: cache, offline: true).agent(withID: "gardener")
        XCTAssertEqual(offlineHere?.isOnTheLot, true)
        let offlineList = await directory(cache: cache, offline: true).roster()
        XCTAssertEqual(offlineList.agents.map(\.id), ["gardener"])

        // Never known: nothing.
        let nobody = await directory(cache: cache).agent(withID: "nobody")
        XCTAssertNil(nobody)
    }

    func testItAsksQuicklyUnlessToldOtherwise() {
        XCTAssertEqual(AgentDirectory.quickSession.configuration.timeoutIntervalForRequest, 5)
    }
}

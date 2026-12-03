import XCTest
@testable import ALifeClient

/// The server's address in the App Group, moved over once from the standard
/// defaults. The tests use suites of their own, made for each test.
final class SharedStoresTests: XCTestCase {
    private var suites: [String] = []

    override func tearDown() {
        for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) }
        suites = []
    }

    /// The name of a suite that starts empty and is cleared after the test.
    private func suite() -> String {
        let name = "dev.neoneon.alife.tests.\(UUID().uuidString)"
        suites.append(name)
        return name
    }

    func testTheAddressMovesFromTheStandardDefaultsOnceAndIsThenTheGroups() throws {
        let group = suite()
        let before = suite() // stands in for the standard defaults
        try XCTUnwrap(UserDefaults(suiteName: before)).set("https://my-mac.example.ts.net", forKey: "ALife.serverURL")
        let store = AppGroupServerURLStore(suiteName: group, legacySuiteName: before)

        XCTAssertEqual(store.load(), URL(string: "https://my-mac.example.ts.net"))
        // It is in the group now.
        XCTAssertEqual(try XCTUnwrap(UserDefaults(suiteName: group)).string(forKey: "ALife.serverURL"), "https://my-mac.example.ts.net")

        // Another address is the group's from then on, and the old one is no longer looked at.
        store.save(URL(string: "https://other.example.ts.net"))
        try XCTUnwrap(UserDefaults(suiteName: before)).set("https://stale.example.ts.net", forKey: "ALife.serverURL")
        XCTAssertEqual(store.load(), URL(string: "https://other.example.ts.net"))
    }

    func testForgettingTheAddressDoesNotBringTheOldOneBack() throws {
        let group = suite()
        let before = suite()
        try XCTUnwrap(UserDefaults(suiteName: before)).set("https://my-mac.example.ts.net", forKey: "ALife.serverURL")
        let store = AppGroupServerURLStore(suiteName: group, legacySuiteName: before)
        XCTAssertNotNil(store.load())
        store.save(nil)
        XCTAssertNil(store.load())
        // Nor from another store on the same group, such as an extension's.
        XCTAssertNil(AppGroupServerURLStore(suiteName: group, legacySuiteName: before).load())
    }

    func testForgettingBeforeEverReadingItDoesNotBringTheOldOneBackEither() throws {
        let group = suite()
        let before = suite()
        try XCTUnwrap(UserDefaults(suiteName: before)).set("https://my-mac.example.ts.net", forKey: "ALife.serverURL")
        let store = AppGroupServerURLStore(suiteName: group, legacySuiteName: before)
        store.save(nil)
        XCTAssertNil(store.load())
    }

    func testWithNothingBeforeThereIsNothing() {
        let store = AppGroupServerURLStore(suiteName: suite(), legacySuiteName: suite())
        XCTAssertNil(store.load())
        store.save(URL(string: "http://localhost:8080"))
        XCTAssertEqual(store.load(), URL(string: "http://localhost:8080"))
    }

    func testTwoStoresOnTheGroupSeeTheSameAddress() {
        let group = suite()
        let app = AppGroupServerURLStore(suiteName: group, legacySuiteName: suite())
        let intent = AppGroupServerURLStore(suiteName: group, legacySuiteName: suite())
        app.save(URL(string: "https://my-mac.example.ts.net"))
        XCTAssertEqual(intent.load(), URL(string: "https://my-mac.example.ts.net"))
    }

    func testTheAgentCacheKeepsWhatItWasGiven() {
        let store = AppGroupAgentCacheStore(suiteName: suite())
        XCTAssertNil(store.load())
        let cache = AgentCache(
            known: [LotAgent(id: "builder", name: "Builder", color: "#F2A633", status: "Working: Edit", isFree: false)],
            onTheLot: ["builder"], savedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        store.save(cache)
        XCTAssertEqual(store.load(), cache)
        store.save(nil)
        XCTAssertNil(store.load())
    }
}

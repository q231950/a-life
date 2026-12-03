import XCTest
@testable import ALifeClient

/// The tasks kept: the last 50, none older than a week.
final class ErrandStoreTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// A clock that stands still at `now`.
    private var clock: @Sendable () -> Date {
        let fixed = now
        return { fixed }
    }
    private var folders: [URL] = []

    override func tearDown() {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders = []
    }

    private func file() -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("errands-\(UUID().uuidString)", isDirectory: true)
        folders.append(folder)
        return folder.appendingPathComponent("errands.json")
    }

    private func errand(_ n: Int, ago: TimeInterval = 0) -> Errand {
        Errand(
            sessionID: "builder", conversationID: "c1", messageID: "m\(n)", task: "Task \(n)", agentName: "Builder",
            sentAt: now.addingTimeInterval(-ago)
        )
    }

    /// Both kinds of store, which keep the same.
    private func stores() -> [(name: String, store: any ErrandStoring)] {
        [
            ("memory", InMemoryErrandStore(now: clock)),
            ("file", FileErrandStore(file: file(), now: clock)),
        ]
    }

    func testTheNewestIsFirst() {
        for (name, store) in stores() {
            store.add(errand(1, ago: 30))
            store.add(errand(2, ago: 20))
            store.add(errand(3, ago: 10))
            XCTAssertEqual(store.recent().map(\.messageID), ["m3", "m2", "m1"], name)
        }
    }

    func testKeepsTheLastFifty() {
        for (name, store) in stores() {
            for n in 1...60 { store.add(errand(n, ago: TimeInterval(1000 - n))) }
            let kept = store.recent()
            XCTAssertEqual(kept.count, ErrandStore.maxCount, name)
            XCTAssertEqual(kept.first?.messageID, "m60", name)
            XCTAssertEqual(kept.last?.messageID, "m11", name)
        }
    }

    func testDropsOnesOverAWeekOld() {
        for (name, store) in stores() {
            store.add(errand(1, ago: ErrandStore.maxAge + 60))
            store.add(errand(2, ago: ErrandStore.maxAge - 60))
            store.add(errand(3, ago: 5))
            XCTAssertEqual(store.recent().map(\.messageID), ["m3", "m2"], name)
        }
    }

    func testOnesInTheStoreWhenItIsBuiltAreKeptToTheSameRules() {
        let store = InMemoryErrandStore([errand(1, ago: ErrandStore.maxAge + 1), errand(2)], now: clock)
        XCTAssertEqual(store.recent().map(\.messageID), ["m2"])
    }

    func testTheSameTaskAddedAgainIsKeptOnce() {
        for (name, store) in stores() {
            store.add(errand(1, ago: 20))
            store.add(errand(2, ago: 10))
            var again = errand(1, ago: 5)
            again.summary = "Build a cafe"
            store.add(again)
            let kept = store.recent()
            XCTAssertEqual(kept.map(\.messageID), ["m1", "m2"], name)
            XCTAssertEqual(kept.first?.summary, "Build a cafe", name)
        }
    }

    func testAFileKeepsThemForAnotherStoreOnTheSameFile() {
        let url = file()
        FileErrandStore(file: url, now: clock).add(errand(1))
        XCTAssertEqual(FileErrandStore(file: url, now: clock).recent().map(\.messageID), ["m1"])
    }

    func testAFileThatCantBeReadIsAsGoodAsNone() throws {
        let url = file()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json at all {".utf8).write(to: url)
        let store = FileErrandStore(file: url, now: clock)
        XCTAssertEqual(store.recent(), [])
        // The next one starts it afresh.
        store.add(errand(1))
        XCTAssertEqual(store.recent().map(\.messageID), ["m1"])
    }

    func testAMissingFileIsAsGoodAsNone() {
        let store = FileErrandStore(file: file(), now: clock)
        XCTAssertEqual(store.recent(), [])
    }
}

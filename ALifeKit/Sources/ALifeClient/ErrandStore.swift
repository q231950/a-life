import Foundation

/// Where the tasks sent from this device are kept, so a shortcut, Siri and
/// the app can find them again, and ask how they are getting on. Only the
/// last few, and only recent ones: see `ErrandStore`.
public protocol ErrandStoring: Sendable {
    /// The tasks kept, newest first.
    func recent() -> [Errand]
    /// Keeps `errand`, the newest, in place of one with the same id.
    func add(_ errand: Errand)
}

/// What every store keeps.
public enum ErrandStore {
    /// The most tasks kept.
    public static let maxCount = 50
    /// How long a task is kept: a week.
    public static let maxAge: TimeInterval = 7 * 24 * 60 * 60

    /// `errands`, newest first, without those older than `maxAge` at `now`
    /// and without all but the newest `maxCount`.
    static func pruned(_ errands: [Errand], now: Date) -> [Errand] {
        let oldest = now.addingTimeInterval(-maxAge)
        let recent = errands.enumerated().filter { $0.element.sentAt >= oldest }
        // Newest first; the order kept among those sent at the same time.
        return recent.sorted { ($0.element.sentAt, $1.offset) > ($1.element.sentAt, $0.offset) }
            .prefix(maxCount).map(\.element)
    }

    /// `errands` with `errand` first, in place of one with its id.
    static func adding(_ errand: Errand, to errands: [Errand], now: Date) -> [Errand] {
        pruned([errand] + errands.filter { $0.id != errand.id }, now: now)
    }
}

/// Keeps the tasks in memory only. For tests and previews.
public final class InMemoryErrandStore: ErrandStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var errands: [Errand]
    private let now: @Sendable () -> Date

    public init(_ errands: [Errand] = [], now: @escaping @Sendable () -> Date = { Date() }) {
        self.errands = errands
        self.now = now
    }

    public func recent() -> [Errand] {
        lock.withLock { ErrandStore.pruned(errands, now: now()) }
    }

    public func add(_ errand: Errand) {
        lock.withLock { errands = ErrandStore.adding(errand, to: errands, now: now()) }
    }
}

/// Keeps the tasks in a JSON file, which the App Group's container holds
/// for the app and its extensions to share. A file that can't be read is as
/// good as none: the next task starts it afresh.
public struct FileErrandStore: ErrandStoring {
    private let file: URL
    private let now: @Sendable () -> Date

    public init(file: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.file = file
        self.now = now
    }

    #if canImport(Darwin)
    /// The store in the App Group `identifier`'s container, or `nil` if
    /// this process has no such group.
    public static func appGroup(_ identifier: String = AppGroupServerURLStore.groupName) -> FileErrandStore? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
            .map { FileErrandStore(file: $0.appendingPathComponent("errands.json")) }
    }
    #endif

    public func recent() -> [Errand] {
        ErrandStore.pruned(load(), now: now())
    }

    public func add(_ errand: Errand) {
        let kept = ErrandStore.adding(errand, to: load(), now: now())
        guard let data = try? JSONEncoder().encode(kept) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    private func load() -> [Errand] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([Errand].self, from: data)) ?? []
    }
}

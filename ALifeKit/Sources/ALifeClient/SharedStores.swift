import Foundation

/// The address of the a-life-server in the App Group, so the app, its
/// intents and its extensions all know it. The first time it is read, it is
/// copied over once from where the app kept it before, the standard
/// `UserDefaults`, so nobody has to enter it again.
public struct AppGroupServerURLStore: ServerURLStoring {
    /// The App Group the app and its extensions share.
    public static let groupName = "group.dev.neoneon.alife"

    private let suiteName: String
    private let key: String
    private let legacySuiteName: String?

    /// `legacySuiteName` is where the address was kept before: the standard
    /// defaults, if `nil`.
    public init(suiteName: String = AppGroupServerURLStore.groupName, key: String = "ALife.serverURL", legacySuiteName: String? = nil) {
        self.suiteName = suiteName
        self.key = key
        self.legacySuiteName = legacySuiteName
    }

    private var migratedKey: String { key + ".movedFromStandardDefaults" }

    private var group: UserDefaults? { UserDefaults(suiteName: suiteName) }

    private var legacy: UserDefaults? {
        if let legacySuiteName { return UserDefaults(suiteName: legacySuiteName) }
        return .standard
    }

    public func load() -> URL? {
        guard let group else { return legacy?.string(forKey: key).flatMap(URL.init(string:)) }
        if let stored = group.string(forKey: key) { return URL(string: stored) }
        // Once: what the app kept before, if anything. Forgetting the address
        // later doesn't bring it back.
        guard !group.bool(forKey: migratedKey) else { return nil }
        group.set(true, forKey: migratedKey)
        guard let old = legacy?.string(forKey: key) else { return nil }
        group.set(old, forKey: key)
        return URL(string: old)
    }

    public func save(_ url: URL?) {
        guard let group else { return }
        group.set(true, forKey: migratedKey)
        group.set(url?.absoluteString, forKey: key)
    }
}

/// Keeps what `AgentDirectory` last heard in the App Group, so Siri and
/// Shortcuts can still name the characters when the server can't be
/// reached.
public struct AppGroupAgentCacheStore: AgentCacheStoring {
    private let suiteName: String
    private let key: String

    public init(suiteName: String = AppGroupServerURLStore.groupName, key: String = "ALife.agentCache") {
        self.suiteName = suiteName
        self.key = key
    }

    public func load() -> AgentCache? {
        UserDefaults(suiteName: suiteName)?.data(forKey: key).flatMap { try? JSONDecoder().decode(AgentCache.self, from: $0) }
    }

    public func save(_ cache: AgentCache?) {
        let defaults = UserDefaults(suiteName: suiteName)
        defaults?.set(cache.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
    }
}

import Foundation
#if canImport(Security)
import Security
#endif

/// Where this device's token for the server is kept: the device token made
/// for it on the server with `add-device`. A token belongs to the server it
/// is for, so each address has its own, and changing server asks for
/// another. The types are still named after the one shared access token the
/// server used to have, so the tokens stored then stay where they are. See
/// Device tokens in a-life-server/README.md.
public protocol AccessTokenStoring: Sendable {
    /// The token for the server at `server`, if there is one.
    func load(for server: URL) -> String?
    /// Stores `token` for the server at `server`, or forgets the stored one
    /// when `token` is `nil`.
    func save(_ token: String?, for server: URL)
}

/// Keeps the tokens in memory only. For tests and previews.
public final class InMemoryAccessTokenStore: AccessTokenStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String]

    public init(_ tokens: [URL: String] = [:]) {
        self.tokens = Dictionary(uniqueKeysWithValues: tokens.map { ($0.key.absoluteString, $0.value) })
    }

    public func load(for server: URL) -> String? { lock.withLock { tokens[server.absoluteString] } }

    public func save(_ token: String?, for server: URL) {
        lock.withLock { tokens[server.absoluteString] = token }
    }
}

#if canImport(Security)
/// Keeps the tokens in the keychain, as generic passwords: service
/// `dev.neoneon.alife.server`, account the server's address.
///
/// They are readable once the device has been unlocked after starting up,
/// so the intents and extensions can use them in the background, and never
/// leave the device or go into a backup. They aren't synchronised through
/// iCloud: each device has its token entered once. On the Mac the data
/// protection keychain is used, which access groups need there.
///
/// With an `accessGroup`, the app and its extensions share them. A group
/// the app isn't signed for (an unsigned build, say) isn't an error: the
/// token is kept in the app's own keychain instead.
public struct KeychainAccessTokenStore: AccessTokenStoring {
    public static let service = "dev.neoneon.alife.server"

    private let accessGroup: String?

    public init(accessGroup: String? = nil) {
        self.accessGroup = accessGroup
    }

    public func load(for server: URL) -> String? {
        for group in groups {
            var query = base(for: server, in: group)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecMissingEntitlement { continue } // not signed for this group
            guard status == errSecSuccess, let data = result as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }
        return nil
    }

    public func save(_ token: String?, for server: URL) {
        for group in groups {
            let query = base(for: server, in: group)
            guard let token, !token.isEmpty else {
                let status = SecItemDelete(query as CFDictionary)
                if status == errSecMissingEntitlement { continue }
                return
            }
            let data = Data(token.utf8)
            var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            if status == errSecItemNotFound {
                var item = query
                item[kSecValueData as String] = data
                item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                status = SecItemAdd(item as CFDictionary, nil)
            }
            if status == errSecMissingEntitlement { continue }
            return
        }
    }

    /// The access group first, if there is one, then the app's own.
    private var groups: [String?] {
        accessGroup.map { [$0, nil] } ?? [nil]
    }

    private func base(for server: URL, in group: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: server.absoluteString,
            kSecAttrSynchronizable as String: false,
        ]
        if let group { query[kSecAttrAccessGroup as String] = group }
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }
}
#endif

import ALifeClient
import Foundation

/// What the App Intents use to reach the server. An intent never uses the
/// app's `ServerConnection`, which is the lot's live connection: it makes
/// one or two plain requests from the address in the App Group and the token
/// in the keychain, short ones, so it works the same whether the app is open
/// or not.
enum IntentServices {
    /// The keychain group the app and its extensions share, which the
    /// Info.plist names (it holds the team's prefix). `nil` in a build that
    /// isn't signed for one.
    static let keychainAccessGroup = Bundle.main.object(forInfoDictionaryKey: "ALifeKeychainAccessGroup") as? String

    static var tokens: any AccessTokenStoring { KeychainAccessTokenStore(accessGroup: keychainAccessGroup) }

    /// Who is on the lot: asks the server for a few seconds, and knows the
    /// last answer when it can't be reached.
    static var directory: AgentDirectory {
        AgentDirectory(serverURL: AppGroupServerURLStore(), tokens: tokens, cache: AppGroupAgentCacheStore())
    }

    /// Sends tasks, and fails fast when the server can't be reached.
    static var sender: ErrandSender {
        ErrandSender(serverURL: AppGroupServerURLStore(), tokens: tokens)
    }

    /// The tasks sent from this device, kept in the App Group for the app, the
    /// intents and its extensions to share, or in memory where there is none.
    static var errands: any ErrandStoring {
        FileErrandStore.appGroup() ?? fallbackErrands
    }

    private static let fallbackErrands = InMemoryErrandStore()

    /// A client for the server, for the one or two plain requests an intent
    /// makes, with the short timeout of `ErrandSender`.
    static func client() throws -> ALifeServerClient {
        guard let url = AppGroupServerURLStore().load() else { throw IntentFailure(ErrandFailure.noServer) }
        return ALifeServerClient(baseURL: url, token: tokens.load(for: url), urlSession: ErrandSender.quickSession)
    }

    /// How `errand` is getting on now, and the session it is in, from the
    /// server.
    static func progress(of errand: Errand) async throws -> (progress: ErrandProgress, state: SessionState) {
        do {
            let state = try await client().state(of: errand.sessionID)
            return (ErrandProgress.of(errand, in: state), state)
        } catch let failure as IntentFailure {
            throw failure
        } catch {
            throw IntentFailure(ErrandFailure(error, agentName: errand.agentName))
        }
    }

    /// A time of day, as Siri and the cards say it.
    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// The characters on the lot now, the ones free to work first. When who
    /// is on the lot differs from what Siri was last told, tells it, so that
    /// it hears "Ask the Conservationist …" for an agent who joined an hour
    /// ago.
    static func roster() async -> AgentListing {
        var listing = await directory.roster()
        listing.agents = listing.agents.filter(\.isFree) + listing.agents.filter { !$0.isFree }
        if listing.isLive { await rememberRoster(listing.agents.map(\.id)) }
        return listing
    }

    private static let rosterKey = "ALife.rosterTold"

    @MainActor
    private static func rememberRoster(_ ids: [String]) {
        let defaults = UserDefaults(suiteName: AppGroupServerURLStore.groupName) ?? .standard
        guard defaults.stringArray(forKey: rosterKey)?.sorted() != ids.sorted() else { return }
        defaults.set(ids, forKey: rosterKey)
        ALifeShortcuts.updateAppShortcutParameters()
    }
}

/// What an intent says when it can't do what it was asked: Siri says it
/// aloud.
struct IntentFailure: Error, CustomLocalizedStringResourceConvertible {
    let message: String

    init(_ message: String) { self.message = message }

    init(_ error: Error) { message = error.localizedDescription }

    var localizedStringResource: LocalizedStringResource { "\(message)" }
}

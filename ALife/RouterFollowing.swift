import ALifeClient
import ALifeSharedUI
import AppIntents
import SwiftUI

/// Follows where the app is asked to go from outside it, whichever way it
/// shows the characters: a tapped notification opens the conversation it is
/// about, at its reply, and Siri, Shortcuts or Spotlight open the one they
/// asked for, each once the server has listed that character. On a cold
/// launch that waits for the connection, for ten seconds at most.
struct RouterFollowing: ViewModifier {
    @Environment(AppModel.self) private var model
    /// Where a tapped notification leads, and this device's registration
    /// for them. Only the iPhone and iPad app has them.
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(PushRegistration.self) private var registration: PushRegistration?
    /// Whether the lot's agent panel shows the conversation, as the panel
    /// keeps it, so a conversation opened from outside shows.
    @AppStorage("agentPanelIsExpanded") private var panelIsExpanded = true

    func body(content: Content) -> some View {
        content
            .task(id: router?.pending) {
                await followTappedNotification()
            }
            .task(id: router?.opening) {
                await followOpening()
            }
            // Siri, Shortcuts and Spotlight opening a character's conversation.
            // Not on macOS, where the intent's own `perform()` opens it.
            #if !os(macOS)
            .onAppIntentExecution(OpenAgentIntent.self) { intent in
                router?.open(session: intent.target.id)
            }
            #endif
    }

    /// Opens the conversation a tapped notification is about, at its reply,
    /// as picking an entry in the log does. A notification from another
    /// server than this one opens the app as it is, since that character may
    /// not be here.
    private func followTappedNotification() async {
        guard let router, let route = router.pending else { return }
        guard registration?.isFromThisServer(route) == true else {
            router.pending = nil
            return
        }
        let found = await model.select(waitingFor: route.session)
        if Task.isCancelled { return }
        router.pending = nil
        guard found else { return }
        panelIsExpanded = true
        router.reply = route.message.map { RequestedReply(session: route.session, message: $0) }
    }

    /// Opens the conversation an intent asked for.
    private func followOpening() async {
        guard let router, let opening = router.opening else { return }
        let found = await model.select(waitingFor: opening.session)
        if Task.isCancelled { return }
        router.opening = nil
        guard found else { return }
        panelIsExpanded = true
    }
}

extension View {
    /// Follows where the app is asked to go from outside it. See
    /// `RouterFollowing`.
    func followingRouter() -> some View {
        modifier(RouterFollowing())
    }
}

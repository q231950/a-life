import ALifeClient
import ALifeMinimal
import ALifeSharedUI
import SwiftUI

/// The window's one view: the interface you chose, Minimal or the lot, and
/// only that one, so the lot isn't built while Minimal shows. Above it, what
/// both need: connecting to the server, Settings, the voices, and following
/// where the app is asked to go from outside it.
///
/// It is the one file in the app that imports `ALifeMinimal`
/// (scripts/check-module-boundaries.sh), and hands it what only the app can
/// do as environment actions: showing Settings and switching to the lot.
struct RootView: View {
    @Environment(ServerConnection.self) private var server
    @Environment(AppModel.self) private var model
    @Environment(Voices.self) private var voices
    /// Where a tapped notification leads. Only the iPhone and iPad app has
    /// them.
    @Environment(AppRouter.self) private var router: AppRouter?
    /// Which interface shows. See `Interface`.
    @AppStorage(Interface.storageKey) private var interface = Interface.minimal
    /// Whether the lot's agent panel shows the conversation, as the panel
    /// keeps it, so a conversation opened from outside shows there.
    @AppStorage("agentPanelIsExpanded") private var panelIsExpanded = true

    var body: some View {
        chosen
            .followingRouter { panelIsExpanded = true }
            .sheet(isPresented: Bindable(model).showsSettings) {
                SettingsView()
            }
            .task {
                server.connect()
                model.showsSettings = server.phase == .needsServer
            }
            .onChange(of: server.phase) { _, phase in
                // Settings is where the access token goes, as the address does.
                if phase == .needsToken { model.showsSettings = true }
            }
            // Again for another server, or once its access token is in.
            .task(id: [server.serverURL?.absoluteString, server.accessToken]) {
                voices.load(from: server.serverClient)
            }
    }

    @ViewBuilder
    private var chosen: some View {
        switch interface {
        case .minimal:
            MinimalRootView()
                .environment(\.showSettings, MinimalAction { model.showsSettings = true })
                .environment(\.showTheLot, MinimalAction { interface = .world })
                .environment(\.narrator, model.narrator)
                .environment(\.requestedReply, requestedReply)
        case .world:
            WorldView()
        }
    }

    /// The reply a tapped notification asked to show, for Minimal's
    /// conversation to scroll to. The lot hands its own in.
    private var requestedReply: Binding<RequestedReply?> {
        guard let router else { return .constant(nil) }
        return Bindable(router).reply
    }
}

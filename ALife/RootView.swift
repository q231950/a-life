import ALifeAudio
import ALifeClient
import ALifeMinimal
import ALifeSharedUI
import ALifeVoice
import SwiftUI

/// The window's one view: the interface you chose, Minimal or the lot, and
/// only that one, so the lot isn't built while Minimal shows. Above it, what
/// both need: connecting to the server, Settings, the voices, and following
/// where the app is asked to go from outside it. While Minimal shows, the
/// narrator is fed from the `AppModel`, with whoever's conversation is open
/// in sight, and in earshot while it is read aloud, or the character you
/// talk to out loud. Talking out loud is Minimal's: an intent asking for it
/// switches to Minimal, and switching to the lot ends it.
///
/// It is the one file in the app that imports `ALifeMinimal`
/// (scripts/check-module-boundaries.sh), and hands it what only the app can
/// do as environment actions: showing Settings, which on a Mac is the app's
/// own Settings window (⌘,), and switching to the lot.
struct RootView: View {
    @Environment(ServerConnection.self) private var server
    @Environment(AppModel.self) private var model
    @Environment(Voices.self) private var voices
    @Environment(SpeechInput.self) private var speechInput
    @Environment(VoiceConversation.self) private var voice
    /// Where a tapped notification leads. Only the iPhone and iPad app has
    /// them.
    @Environment(AppRouter.self) private var router: AppRouter?
    /// Which interface shows. See `Interface`.
    @AppStorage(Interface.storageKey) private var interface = Interface.minimal
    /// Whether the lot's agent panel shows the conversation, as the panel
    /// keeps it, so a conversation opened from outside shows there.
    @AppStorage("agentPanelIsExpanded") private var panelIsExpanded = true
    /// Whether Minimal reads the open conversation aloud, from Settings.
    @AppStorage(RootView.readsAloudKey) private var readsAloud = false

    /// How long a pause ends what you say out loud, from Settings.
    @AppStorage(RootView.pauseKey) private var pause = EndOfUtterance.Pause.normal

    /// The key Settings' Read the open conversation aloud is kept under.
    static let readsAloudKey = "readsOpenConversationAloud"
    /// The key Settings' pause before sending what you said is kept under.
    static let pauseKey = "voicePause"
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif

    var body: some View {
        chosen
            .followingRouter { panelIsExpanded = true }
            .sheet(isPresented: Bindable(model).showsSettings) {
                SettingsView()
            }
            .task {
                server.connect()
                if server.phase == .needsServer { showSettings() }
            }
            .onChange(of: server.phase) { _, phase in
                // Settings is where the device token goes, as the address does.
                if phase == .needsToken { showSettings() }
            }
            // Again for another server, or once its device token is in.
            .task(id: [server.serverURL?.absoluteString, server.accessToken]) {
                voices.load(from: server.serverClient)
            }
            .onChange(of: readsAloud, initial: true) { _, readsAloud in
                model.readsOpenConversationAloud = readsAloud
            }
            .onChange(of: pause, initial: true) { _, pause in
                voice.pause = pause
            }
            .task(id: router?.talking) {
                await followTalking()
            }
    }

    @ViewBuilder
    private var chosen: some View {
        switch interface {
        case .minimal:
            MinimalRootView()
                .environment(\.showSettings, MinimalAction { showSettings() })
                .environment(\.showTheLot, MinimalAction { interface = .world })
                .environment(\.narrator, model.narrator)
                .environment(\.requestedReply, requestedReply)
                .environment(\.speechListener, speechInput)
                .environment(\.voiceModelStatus, voices)
                // With no lot to stand on, the narrator hears whoever's
                // conversation is open; the lot feeds it from where you stand.
                .onAppear { model.startNarrating() }
                .onDisappear {
                    voice.end()
                    model.stopNarrating()
                }
        case .world:
            WorldView()
        }
    }

    /// Opens Settings: on a Mac in Minimal, the app's own Settings window,
    /// as ⌘, does; otherwise as a sheet over the window.
    private func showSettings() {
        #if os(macOS)
        if interface == .minimal {
            openSettings()
            return
        }
        #endif
        model.showsSettings = true
    }

    /// Starts talking out loud, as an intent asked: in Minimal, with the
    /// character it named once the server has listed it, or hands-free.
    private func followTalking() async {
        guard let router, let talking = router.talking else { return }
        if interface != .minimal {
            interface = .minimal
            // Minimal feeds the narrator once it shows.
            await Task.yield()
        }
        if let id = talking.session {
            guard await model.select(waitingFor: id) else {
                router.talking = nil
                return
            }
        }
        if Task.isCancelled { return }
        router.talking = nil
        await voice.start(with: talking.session)
    }

    /// What Minimal's conversation was asked to show, from a tapped
    /// notification, Waiting for you or a helper's page, for it to scroll
    /// to. The lot hands its own in.
    private var requestedReply: Binding<RequestedReply?> {
        guard let router else { return .constant(nil) }
        return Bindable(router).reply
    }
}

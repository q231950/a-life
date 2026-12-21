import ALifeAudio
import ALifeClient
import ALifeSharedUI
import ALifeVoice
import RealityKit
import SwiftUI

@main
struct ALifeApp: App {
    /// The app's connection to the a-life-server, and through it a session
    /// per character. The sessions themselves live on the server.
    @State private var server: ServerConnection
    /// The characters' voices, which speak on this device.
    @State private var voices: Voices
    /// Who you're talking to, what's open, and the narrator, which says the
    /// characters' lines and keeps their calls.
    @State private var model: AppModel
    /// The microphone, and speech recognition on this device.
    @State private var speechInput: SpeechInput
    /// Talking to the characters out loud: one at a time, in the app as a
    /// whole.
    @State private var voice: VoiceConversation
    /// The tones that go with talking out loud, and the headphones'
    /// play/pause.
    @State private var sounds: ConversationSounds
    #if os(iOS)
    /// Push notifications when a character finishes, and where tapping one
    /// leads. The iPhone and iPad app only.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var registration: PushRegistration
    #endif
    #if os(macOS)
    /// How big the words are, as View > Make Text Bigger and Smaller set it
    /// (`TextScale`), kept between launches.
    @AppStorage(TextScale.storageKey) private var textScale = TextScale.normal
    /// Which interface shows, for the View menu to switch. See `Interface`.
    @AppStorage(Interface.storageKey) private var interface = Interface.minimal
    #endif

    init() {
        // The server's address is in the App Group and the access token in
        // the keychain, both of which the intents read too.
        let server = ServerConnection(
            serverURLStore: AppGroupServerURLStore(),
            accessTokenStore: KeychainAccessTokenStore(accessGroup: IntentServices.keychainAccessGroup)
        )
        _server = State(initialValue: server)
        let voices = Voices()
        _voices = State(initialValue: voices)
        #if os(iOS)
        let notifications: any NotificationClearing = DeliveredNotifications()
        #else
        let notifications: any NotificationClearing = NoNotifications()
        #endif
        // Which replies you have heard is kept between launches, for missed calls.
        let model = AppModel(
            server: server,
            speechEngine: voices,
            heardStore: UserDefaultsHeardRepliesStore(),
            notifications: notifications
        )
        _model = State(initialValue: model)
        let speechInput = SpeechInput(voices: voices)
        _speechInput = State(initialValue: speechInput)
        let voice = VoiceConversation(server: server, model: model, listener: speechInput)
        _voice = State(initialValue: voice)
        let sounds = ConversationSounds(following: voice)
        sounds.start()
        _sounds = State(initialValue: sounds)
        #if os(iOS)
        _registration = State(initialValue: PushRegistration(
            server: server,
            environment: AppDelegate.pushEnvironment,
            bundleID: Bundle.main.bundleIdentifier ?? "dev.neoneon.alife",
            deviceName: UIDevice.current.name
        ))
        #endif

        TileComponent.registerComponent()
        LotComponent.registerComponent()
        WalkComponent.registerComponent()
        SheepComponent.registerComponent()
        CommuteComponent.registerComponent()
        RoomTileComponent.registerComponent()
        VisitComponent.registerComponent()
        BurstComponent.registerComponent()
        SpinComponent.registerComponent()
        BlinkComponent.registerComponent()
        HorseComponent.registerComponent()
        AnimalComponent.registerComponent()
        PenAnimalComponent.registerComponent()
        RingComponent.registerComponent()
        SkyComponent.registerComponent()
        NightLightsComponent.registerComponent()
        NightBulbComponent.registerComponent()
        PaintComponent.registerComponent()
        BoxEdgesComponent.registerComponent()
        CameraRigComponent.registerComponent()
        WritingComponent.registerComponent()
        HologramComponent.registerComponent()
        RoomLightsComponent.registerComponent()
        RoomGlowComponent.registerComponent()
        NyanComponent.registerComponent()
        WalkSystem.registerSystem()
        SheepSystem.registerSystem()
        CommuteSystem.registerSystem()
        VisitSystem.registerSystem()
        BurstSystem.registerSystem()
        TurbineSystem.registerSystem()
        BarnSystem.registerSystem()
        RingSystem.registerSystem()
        DaySystem.registerSystem()
        BulbFlickerSystem.registerSystem()
        CameraRigSystem.registerSystem()
        HologramSystem.registerSystem()
        RoomLightSystem.registerSystem()
        NyanSystem.registerSystem()
    }

    // Spelled out because RealityKit has a `Scene` type too.
    var body: some SwiftUI.Scene {
        WindowGroup {
            // Everything both interfaces read is put in the environment
            // here, above the switch between them.
            RootView()
                .environment(server)
                .environment(model)
                .environment(voices)
                .environment(speechInput)
                .environment(voice)
                .environment(AppRouter.shared)
                // Siri hears the characters' names as they are on the lot.
                .task(id: server.sessions.map(\.id)) {
                    ALifeShortcuts.updateAppShortcutParameters()
                }
                #if os(iOS)
                .environment(registration)
                .task {
                    appDelegate.attach(server: server, registration: registration)
                    await PushPermission.resume(registration)
                }
                .onChange(of: server.serverURL) {
                    // Moves the registration to the new server.
                    Task { await registration.refresh() }
                }
                .onChange(of: server.accessToken) {
                    // A server that wanted its token may take the registration now.
                    Task { await registration.refresh() }
                }
                #endif
                #if os(macOS)
                .environment(\.textScale, TextScale.clamped(textScale))
                // Words with no font of their own, at the size picked.
                .font(TextScale.isNormal(textScale) ? nil : Font.scaled(.body, by: textScale))
                .background { BiggerTextShortcut(scale: $textScale) }
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1100, height: 800)
        .commands {
            InterfaceCommands(interface: $interface)
            MinimalCommands(server: server, model: model, isShowing: interface == .minimal)
            TextSizeCommands(scale: $textScale)
        }
        #endif

        #if os(macOS)
        // Settings as a window of its own (⌘,), which Minimal opens too.
        SwiftUI.Settings {
            SettingsView()
                .environment(server)
                .environment(model)
                .environment(voices)
                .environment(speechInput)
                .environment(\.textScale, TextScale.clamped(textScale))
        }
        #endif
    }
}

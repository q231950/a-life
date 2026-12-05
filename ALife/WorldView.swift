import ALifeClient
import AppIntents
import RealityKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

struct WorldView: View {
    @Environment(ServerConnection.self) private var server
    @Environment(Voices.self) private var voices
    /// How big the words are, which the names over the characters and the
    /// buildings follow too.
    @Environment(\.textScale) private var textScale
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    /// Where a tapped notification leads, and this device's registration
    /// for them. Only the iPhone and iPad app has them.
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(PushRegistration.self) private var registration: PushRegistration?
    @State private var world: World?
    /// Says the characters' lines out loud while you stand near them.
    @State private var narrator: Narrator?
    /// The character you are talking to. `nil` means the first one.
    @State private var selectedID: String?
    @State private var showsSettings = false
    @State private var showsLog = false
    /// How wide the panels at the top left are, the usage and the context,
    /// so the status pill keeps clear of them. 0 while neither shows.
    @State private var topLeftWidth: CGFloat = 0
    /// Whether the agent panel shows the conversation, as the panel keeps it.
    @AppStorage("agentPanelIsExpanded") private var panelIsExpanded = true
    /// Each character's shirt on the lot, for the panel to show them in.
    @State private var shirts: [String: PlatformColor] = [:]
    /// Choosing where the Builder builds, which the Builder's conversation
    /// starts and the lot shows.
    @State private var placing = Placing()
    /// What a drag that is under way does: drag the hologram being placed,
    /// keeping where you took hold of it, or turn the camera.
    @State private var dragging: Dragging?
    /// How big the lot's view is, to tell which tile is under your finger.
    @State private var viewSize: CGSize = .zero
    /// The blueprint you tapped, to ask whether to tear it up.
    @State private var tappedBlueprint: Blueprint?
    #if os(macOS)
    @State private var scrollMonitor: Any?
    /// Whether the lot takes the keys, while you place a building.
    @FocusState private var lotIsFocused: Bool
    #endif

    // The view is built up in stages, each a property of its own, so that
    // no one expression is too long for the compiler to make sense of.

    var body: some View {
        lotWithPanels
            .sheet(isPresented: $showsSettings) {
                SettingsView()
            }
            .sheet(isPresented: $showsLog) {
                EventLogView { id in
                    selectedID = id
                    panelIsExpanded = true
                }
                .environment(\.shirts, shirts)
            }
            .task {
                server.connect()
                showsSettings = server.phase == .needsServer
            }
            .onChange(of: server.phase) { _, phase in
                // Settings is where the access token goes, as the address does.
                if phase == .needsToken { showsSettings = true }
            }
            #if os(macOS)
            .onAppear(perform: startScrollZoom)
            .onDisappear(perform: stopScrollZoom)
            #endif
    }

    /// The lot itself, which you tap, drag and pinch.
    private var lot: some View {
        RealityView { content in
            let world = World()
            world.setDayClock(.lot(for: server.usage), eases: false)
            world.show(server.lot, popsUp: false)
            world.show(residents, selectedID: selected?.id)
            world.setTextScale(textScale)
            content.add(world.root)
            self.world = world
            shirts = world.shirts
        }
        .ignoresSafeArea()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewSize = $0 }
        .gesture(tap)
        .simultaneousGesture(orbit)
        .simultaneousGesture(zoom)
    }

    /// The lot, following the characters, the lot's news, the time of day
    /// and the notifications you tap.
    private var followingLot: some View {
        lot
            .onChange(of: residents) { _, residents in
                world?.show(residents, selectedID: selected?.id)
                shirts = world?.shirts ?? [:]
            }
            .onChange(of: selected?.id) { _, id in
                world?.show(residents, selectedID: id)
            }
            .onChange(of: textScale) { _, scale in
                world?.setTextScale(scale)
            }
            .onChange(of: selectedID) { _, id in
                // Opening a character's conversation shows what it said, so its
                // missed call can go.
                if let id { narrator?.clearMissedCall(from: id) }
                #if os(iOS)
                // Nor its notifications.
                if let id { PushPermission.removeDelivered(about: id) }
                #endif
            }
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
            .onChange(of: speakers) { _, speakers in
                narrator?.listen(to: speakers, inEarshot: world?.residentsInEarshot() ?? [])
            }
            // Again for another server, or once its access token is in.
            .task(id: [server.serverURL?.absoluteString, server.accessToken]) {
                voices.load(from: server.serverClient)
            }
            .task {
                await keepEarshot()
            }
            .onChange(of: server.lot) { old, new in
                // Only news from the server this app has heard from already
                // pops up, not what was on the lot when it connected, nor what
                // went up while it was away and comes in one go on reconnecting.
                world?.show(new, popsUp: server.lotIsNews && old.revision > 0 && new.revision > old.revision)
                placing.rearrange(on: new)
            }
            .onChange(of: server.usage) { _, usage in
                // The lot's day is the usage window; the sky eases over to a
                // new one.
                world?.setDayClock(.lot(for: usage))
            }
    }

    /// The lot, while you choose where the Builder builds: its hologram,
    /// moved with taps, drags and (on a Mac) the keys, and the blueprints
    /// you can tear up.
    private var placingOnLot: some View {
        followingLot
            .onChange(of: placing.requested) { _, building in
                guard let building, let world else { return }
                let size = building.usualSize
                let area = world.startingArea(width: size.width, depth: size.depth, on: server.lot)
                placing.begin(building, at: area, on: server.lot)
                world.camera.focus(on: world.centre(of: area))
                #if os(macOS)
                lotIsFocused = true
                #endif
            }
            .onChange(of: placing.placement) { _, placement in
                world?.showPlacement(placement)
            }
            #if os(iOS)
            // A light tap each time the hologram snaps to a new tile, and
            // another when something starts to move aside.
            .sensoryFeedback(.selection, trigger: placing.placement?.area)
            .sensoryFeedback(.impact(weight: .light), trigger: movesAsideCount) { (old: Int, new: Int) -> Bool in new > old }
            #endif
            #if os(macOS)
            // The arrow keys move the hologram a tile, and R turns it.
            .focusable(placing.placement != nil)
            .focused($lotIsFocused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, "r"]) { (press: KeyPress) -> KeyPress.Result in
                move(by: press.key)
            }
            #endif
            .confirmationDialog(
                "Tear up the blueprint?",
                isPresented: asksToTearUp,
                titleVisibility: .visible,
                presenting: tappedBlueprint
            ) { (blueprint: Blueprint) in
                Button("Tear up the blueprint", role: .destructive) {
                    Task { try? await server.tearUpBlueprint(blueprint.id) }
                }
                Button("Keep it", role: .cancel) {}
            } message: { (blueprint: Blueprint) in
                Text("\(blueprint.name) won't be built, and the Builder is told not to. Whatever was moved aside for it stays where it is.")
            }
    }

    /// How many things move aside for the building being placed, for a
    /// light tap when that goes up.
    private var movesAsideCount: Int {
        placing.placement?.arrangement?.moves.count ?? 0
    }

    /// Whether to ask about tearing up the blueprint you tapped; saying
    /// either way forgets it.
    private var asksToTearUp: Binding<Bool> {
        Binding(
            get: { tappedBlueprint != nil },
            set: { if !$0 { tappedBlueprint = nil } }
        )
    }

    /// The lot with the status bar, the usage and the agent panel over it.
    private var lotWithPanels: some View {
        placingOnLot
            .overlay(alignment: .top) {
                SessionStatusBar(showsSettings: $showsSettings, showsLog: $showsLog)
                    // Kept clear of the panels at the top left on both sides, so
                    // it stays centred; on a narrow screen, only on the left, so
                    // it has the room to the right of them.
                    .padding(.leading, topLeftWidth > 0 ? topLeftWidth + 8 : 0)
                    .padding(.trailing, topLeftWidth > 0 && !isNarrow ? topLeftWidth + 8 : 0)
                    .padding()
            }
            .overlay(alignment: .topLeading) {
                // The usage, and under it how full the session of the character
                // you're talking to is, both as wide as the wider of the two.
                EqualWidthColumn {
                    UsagePanel()
                    if let selected {
                        // A fresh one for each character, so the ring doesn't
                        // sweep over from someone else's.
                        ContextPanel(session: selected)
                            .id(selected.id)
                            .environment(\.shirts, shirts)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { topLeftWidth = $0 }
                .padding()
            }
            .overlay(alignment: .bottom) {
                AgentPanel(selectedID: $selectedID)
                    .environment(placing)
                    .environment(\.shirts, shirts)
                    .environment(\.narrator, narrator)
                    .padding()
            }
    }

    /// Whether there is little room across, as on an iPhone held upright.
    private var isNarrow: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    /// Opens the conversation a tapped notification is about, at its reply,
    /// as picking an entry in the log does, once the server has listed that
    /// character: on a cold launch that waits for the connection, for ten
    /// seconds at most. A notification from another server than this one
    /// opens the app as it is, since that character may not be here.
    private func followTappedNotification() async {
        guard let router, let route = router.pending else { return }
        guard registration?.isFromThisServer(route) == true else {
            router.pending = nil
            return
        }
        for _ in 0..<100 where server.session(route.session) == nil {
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return }
        }
        router.pending = nil
        guard server.session(route.session) != nil else { return }
        selectedID = route.session
        panelIsExpanded = true
        router.reply = route.message.map { AppRouter.Reply(session: route.session, message: $0) }
    }

    /// Opens the conversation an intent asked for, once the server has listed
    /// that character: on a cold launch that waits for the connection, for ten
    /// seconds at most.
    private func followOpening() async {
        guard let router, let opening = router.opening else { return }
        for _ in 0..<100 where server.session(opening.session) == nil {
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return }
        }
        router.opening = nil
        guard server.session(opening.session) != nil else { return }
        selectedID = opening.session
        panelIsExpanded = true
    }

    /// The character you are talking to.
    private var selected: AgentSession? {
        server.session(selectedBy: selectedID)
    }

    /// What the lot shows of each session.
    private var residents: [World.Resident] {
        server.sessions.map { session in
            World.Resident(
                id: session.id,
                name: session.name,
                color: session.color,
                // It stays at its desk until you've heard it out.
                isAtWork: session.isOnTheJob || narrator?.hasSomethingToSay(session.id) == true,
                isWaitingForYou: session.isWaitingForYou,
                isCalling: narrator?.isCalling(session.id) == true,
                subagents: session.subagents.map(\.id),
                lastSaid: session.transcript.last(where: { $0.kind == .agent }).map { OfficePlan.whiteboardText($0.text) },
                // Only while it works; otherwise the screen just glows.
                screen: session.isOnTheJob ? session.context.map(\.screenLines).flatMap { $0.isEmpty ? nil : $0 } : nil
            )
        }
    }

    // MARK: Voices

    /// What each character has said lately, and whether it's still on the
    /// job, for the narrator. Only what it said since you came: what it did
    /// while you were away, or while finishing a job it had before, is left
    /// out of `newMessages`, and only goes to the log. A job it finished
    /// while you were away is a missed call.
    private var speakers: [Narrator.Speaker] {
        server.sessions.map {
            Narrator.Speaker(
                id: $0.id, name: $0.name, messages: $0.newMessages, isWorking: $0.isOnTheJob,
                finishedWhileAway: $0.finishedWhileAway
            )
        }
    }

    /// Keeps an ear on who is close enough to hear, as you and the
    /// characters walk about, so a character you walk away from stops
    /// talking, and calls you with the rest once its job is done. Its calls
    /// go in the log too, and which replies you have heard is kept between
    /// launches, for missed calls.
    private func keepEarshot() async {
        let narrator = Narrator(engine: voices, log: server.log, heardStore: UserDefaultsHeardRepliesStore())
        self.narrator = narrator
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
            narrator.listenerMoved(inEarshot: world?.residentsInEarshot() ?? [])
        }
        narrator.hush()
    }

    // MARK: Gestures

    /// Tap (or click) a character to talk to it, a blueprint to tear it up,
    /// or a floor tile, on the lot or in a room in the office, to walk there.
    /// While you place a building, a tile moves its hologram there instead.
    private var tap: some Gesture {
        SpatialTapGesture()
            .targetedToAnyEntity()
            .onEnded { value in
                if let id = world?.residentID(of: value.entity) {
                    selectedID = id
                } else if let blueprint = world?.blueprint(of: value.entity) {
                    tappedBlueprint = blueprint
                } else if placing.placement != nil, let tile = world?.tile(of: value.entity) {
                    placing.move(centredOn: tile.x, tile.z, on: server.lot)
                } else {
                    world?.walk(to: value.entity)
                }
            }
    }

    /// What a drag does.
    private enum Dragging {
        /// Turns and tilts the camera.
        case orbit
        /// Drags the hologram being placed, held this many tiles from its
        /// top left corner.
        case hologram(dx: Int, dy: Int)
    }

    /// Drag to turn and tilt the camera, or, starting on the hologram of a
    /// building you are placing, to drag it about the lot.
    private var orbit: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                if dragging == nil {
                    dragging = startDrag(at: value.startLocation)
                }
                if case .hologram(let dx, let dy)? = dragging {
                    if let tile = world?.tile(at: value.location, in: viewSize) {
                        placing.move(x: tile.x - dx, y: tile.z - dy, on: server.lot)
                    }
                } else {
                    world?.camera.drag(by: value.translation)
                }
            }
            .onEnded { _ in
                if case .hologram? = dragging {} else {
                    world?.camera.endDrag()
                }
                dragging = nil
            }
    }

    /// What a drag starting at `point` does: drags the hologram being
    /// placed if it starts on its tiles, or else turns the camera.
    private func startDrag(at point: CGPoint) -> Dragging {
        guard let area = placing.placement?.area,
              let tile = world?.tile(at: point, in: viewSize),
              area.contains(x: tile.x, y: tile.z) else { return .orbit }
        return .hologram(dx: tile.x - area.x, dy: tile.z - area.y)
    }

    #if os(macOS)
    /// Moves the hologram being placed a tile with the arrow keys, or turns
    /// it with R.
    private func move(by key: KeyEquivalent) -> KeyPress.Result {
        guard placing.placement != nil else { return .ignored }
        switch key {
        case .leftArrow: placing.nudge(dx: -1, dy: 0, on: server.lot)
        case .rightArrow: placing.nudge(dx: 1, dy: 0, on: server.lot)
        case .upArrow: placing.nudge(dx: 0, dy: -1, on: server.lot)
        case .downArrow: placing.nudge(dx: 0, dy: 1, on: server.lot)
        case "r": placing.turn(on: server.lot)
        default: return .ignored
        }
        return .handled
    }
    #endif

    /// Pinch to zoom.
    private var zoom: some Gesture {
        MagnifyGesture()
            .onChanged { value in world?.camera.zoom(by: value.magnification) }
            .onEnded { _ in world?.camera.endZoom() }
    }

    #if os(macOS)
    /// SwiftUI has no scroll-wheel gesture, so listen for the events directly,
    /// and zoom only when you scroll over the lot itself, not over the panel,
    /// the buttons or anything else laid over it.
    private func startScrollZoom() {
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            let delta = event.scrollingDeltaY
            MainActor.assumeIsolated {
                if event.isOverLot {
                    world?.camera.scroll(by: delta)
                }
            }
            return event
        }
    }

    private func stopScrollZoom() {
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
        }
        scrollMonitor = nil
    }
    #endif
}

#if os(macOS)
extension NSEvent {
    /// Whether the pointer is over the lot itself rather than something laid
    /// over it. SwiftUI's overlays answer AppKit's hit test themselves, so
    /// only open lot finds the RealityView's own view underneath.
    @MainActor
    var isOverLot: Bool {
        guard let content = window?.contentView else { return false }
        let point = content.superview?.convert(locationInWindow, from: nil) ?? locationInWindow
        var view = content.hitTest(point)
        while let candidate = view {
            if candidate is ARView { return true }
            view = candidate.superview
        }
        return false
    }
}
#endif

#Preview {
    WorldView()
        .environment(ServerConnection(serverURLStore: InMemoryServerURLStore()))
        .environment(Voices())
}

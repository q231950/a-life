import ALifeClient
import ALifeSharedUI
import RealityKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

struct WorldView: View {
    @Environment(ServerConnection.self) private var server
    /// Who you're talking to, what's open, and the narrator.
    @Environment(AppModel.self) private var model
    @Environment(Voices.self) private var voices
    /// Where a tapped notification leads, for the conversation to scroll to
    /// its reply.
    @Environment(AppRouter.self) private var router: AppRouter?
    /// How big the words are, which the names over the characters and the
    /// buildings follow too.
    @Environment(\.textScale) private var textScale
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @State private var world: World?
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
            .sheet(isPresented: Bindable(model).showsSettings) {
                SettingsView()
            }
            .sheet(isPresented: Bindable(model).showsLog) {
                EventLogView { id in
                    model.select(id)
                    panelIsExpanded = true
                }
                .environment(\.shirts, shirts)
            }
            .task {
                server.connect()
                model.showsSettings = server.phase == .needsServer
            }
            .onChange(of: server.phase) { _, phase in
                // Settings is where the access token goes, as the address does.
                if phase == .needsToken { model.showsSettings = true }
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

    /// The lot, following the characters, the lot's news and the time of
    /// day.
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
            .onChange(of: model.speakers) { _, speakers in
                model.narrator.listen(to: speakers, inEarshot: world?.residentsInEarshot() ?? [])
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
                SessionStatusBar(showsSettings: Bindable(model).showsSettings, showsLog: Bindable(model).showsLog)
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
                AgentPanel(selectedID: selectedID)
                    .environment(placing)
                    .environment(\.shirts, shirts)
                    .environment(\.narrator, model.narrator)
                    .environment(\.requestedReply, requestedReply)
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

    /// The character you are talking to. Nobody picked means the first one.
    private var selected: AgentSession? {
        server.session(selectedBy: model.selectedID)
    }

    /// Who you're talking to, for the agent panel to show and change.
    private var selectedID: Binding<String?> {
        Binding(get: { model.selectedID }, set: { model.select($0) })
    }

    /// The reply a tapped notification asked to show, for the
    /// conversation to scroll to.
    private var requestedReply: Binding<RequestedReply?> {
        guard let router else { return .constant(nil) }
        return Bindable(router).reply
    }

    /// What the lot shows of each session.
    private var residents: [World.Resident] {
        server.sessions.map { session in
            World.Resident(
                id: session.id,
                name: session.name,
                color: session.color,
                // It stays at its desk until you've heard it out.
                isAtWork: session.isOnTheJob || model.narrator.hasSomethingToSay(session.id),
                isWaitingForYou: session.isWaitingForYou,
                isCalling: model.narrator.isCalling(session.id),
                subagents: session.subagents.map(\.id),
                lastSaid: session.transcript.last(where: { $0.kind == .agent }).map { OfficePlan.whiteboardText($0.text) },
                // Only while it works; otherwise the screen just glows.
                screen: session.isOnTheJob ? session.context.map(\.screenLines).flatMap { $0.isEmpty ? nil : $0 } : nil
            )
        }
    }

    // MARK: Voices

    /// Keeps an ear on who is close enough to hear, as you and the
    /// characters walk about, so a character you walk away from stops
    /// talking, and calls you with the rest once its job is done.
    private func keepEarshot() async {
        let narrator = model.narrator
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
                    model.select(id)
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
    let server = ServerConnection(serverURLStore: InMemoryServerURLStore())
    let voices = Voices()
    WorldView()
        .environment(server)
        .environment(AppModel(server: server, speechEngine: voices))
        .environment(voices)
}

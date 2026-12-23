import ALifeClient
import ALifeSharedUI
import SwiftUI

/// How the server connection is doing, who is busy or waiting for you, the
/// button that opens the log, with a badge counting what happened while you were away and you haven't seen,
/// and the one that opens the settings.
struct SessionStatusBar: View {
    @Environment(ServerConnection.self) private var server
    @Binding var showsSettings: Bool
    @Binding var showsLog: Bool

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            Text(statusText)
                .scaledFont(.footnote)
                .lineLimit(2)
            Button("Log", systemImage: "list.bullet.rectangle") {
                showsLog = true
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .overlay(alignment: .topTrailing) {
                if unseen > 0 {
                    Text(unseen > 99 ? "99+" : "\(unseen)")
                        .scaledFont(.caption2, weight: .bold).monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(Color.red, in: Capsule())
                        .offset(x: 10, y: -8)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityValue(unseen == 0 ? "Nothing new" : "\(unseen) new")
            Button("Settings", systemImage: "gearshape") {
                showsSettings = true
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.thinMaterial, in: Capsule())
    }

    /// How many of the log's entries you haven't seen.
    private var unseen: Int { server.log.unseenWhileAwayCount }
    private var waiting: [String] { server.sessions.filter { $0.isWaitingForYou }.map { $0.name } }
    private var working: [String] { server.sessions.filter { $0.status == .running }.map { $0.name } }
    /// Who is waiting for the usage limit to reset, and when the first is back.
    private var resting: [AgentSession] {
        server.sessions.filter { $0.resumesAt != nil }.sorted { $0.resumesAt! < $1.resumesAt! }
    }

    private var statusText: String {
        switch server.phase {
        case .needsServer: return "Set a server to meet the characters"
        case .needsToken: return "This server needs a device token. See Settings"
        case .connecting: return "Connecting…"
        case .reconnecting(let reason): return "Reconnecting… \(reason)"
        case .disconnected: return "Disconnected"
        case .live: break
        }
        if !waiting.isEmpty {
            return "\(ListFormatter.localizedString(byJoining: waiting)) \(waiting.count == 1 ? "is" : "are") waiting for you"
        }
        if !working.isEmpty {
            return "\(ListFormatter.localizedString(byJoining: working)) \(working.count == 1 ? "is" : "are") working"
        }
        if let first = resting.first, let back = first.resumesAt {
            let names = ListFormatter.localizedString(byJoining: resting.map(\.name))
            return "\(names) \(resting.count == 1 ? "is" : "are") waiting for the usage limit, back at \(back.formatted(date: .omitted, time: .shortened))"
        }
        return "Everyone is idle"
    }

    private var statusColor: Color {
        switch server.phase {
        case .live: return !waiting.isEmpty ? .orange : !working.isEmpty ? .green : .secondary
        case .needsServer, .needsToken, .reconnecting: return .orange
        default: return .yellow
        }
    }
}

/// Who you are talking to, and the conversation with them: everything said
/// so far, the tools the character used, its requests for a yes or no, and a
/// field for what to say next. Each character has a session of its own.
///
/// It folds down to a bar with each character's status, so the lot can be
/// seen in full.
struct AgentPanel: View {
    @Environment(ServerConnection.self) private var server
    /// The character you are talking to. `nil` means the first one.
    @Binding var selectedID: String?
    /// Whether the conversation is showing. Remembered between launches.
    @AppStorage("agentPanelIsExpanded") private var isExpanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let session = server.session(selectedBy: selectedID) {
                OngoingCallBar()
                IncomingCallBar(take: take(callFrom:), decline: { model.decline(callFrom: $0) })
                HStack(spacing: 6) {
                    if server.sessions.count > 1 {
                        CharacterPicker(selectedID: session.id) { id in
                            // Switch at once. On iOS a button's tap can carry
                            // an animation, which would swap the conversation
                            // with its slide and send the buttons flying as
                            // the panel changes height.
                            var transaction = Transaction(animation: nil)
                            transaction.disablesAnimations = true
                            withTransaction(transaction) {
                                selectedID = id
                                isExpanded = true
                            }
                        }
                    } else if !isExpanded {
                        CharacterStatus(session: session)
                    }
                    AutoApproveToggle(session: session)
                    Spacer(minLength: 0)
                    Button(isExpanded ? "Hide the conversation" : "Show the conversation",
                           systemImage: isExpanded ? "chevron.down" : "chevron.up") {
                        withAnimation(.snappy) { isExpanded.toggle() }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
                if let placing, placing.placement != nil {
                    // Choosing where the Builder builds takes the place of
                    // the conversation, so more of the lot shows.
                    PlacementBar(placing: placing)
                } else if isExpanded {
                    // A fresh view per character, so a half-typed message can't
                    // end up with someone it wasn't meant for. It grows only
                    // so tall before it scrolls, so the lot stays in view.
                    ConversationView(session: session, historyMaxHeight: 300) { startMessage in
                        LotRequests(session: session, startMessage: startMessage)
                    }
                    .id(session.id)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            } else {
                Text(server.phase == .live ? "There's no one on the lot." : "Connect to a server to meet the characters.")
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: 520)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    /// Answers a character's call, or calls it back: shows its conversation
    /// and plays what you missed in its voice.
    private func take(callFrom id: String) {
        // Taken before its conversation opens, which would clear a missed
        // call before it could be called back.
        narrator?.take(callFrom: id)
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            selectedID = id
            isExpanded = true
        }
    }

    @Environment(\.narrator) private var narrator
    /// Who you're talking to, and declining a call.
    @Environment(AppModel.self) private var model
    /// Choosing where the Builder builds, if the lot offers it.
    @Environment(Placing.self) private var placing: Placing?
}

/// What only the lot adds to a conversation, above its message field: for
/// the Builder and the Conservationist, the row of pictures of what they can
/// make, which starts a request for one, and for the Builder, Choose where
/// to build, which starts placing a building's hologram on the lot.
private struct LotRequests: View {
    @Environment(ServerConnection.self) private var server
    /// Choosing where the Builder builds, if the lot offers it.
    @Environment(Placing.self) private var placing: Placing?
    let session: AgentSession
    /// Puts words in the message field, to start a message with.
    let startMessage: (String) -> Void

    /// Whether a request can be made now: connected, and the character
    /// isn't waiting for your answer.
    private var canAsk: Bool {
        server.phase == .live && !session.isWaitingForYou
    }

    var body: some View {
        // What the Builder and the Conservationist can make, to start a
        // request for one.
        let suggestions = LotSuggestion.offered(by: session.id)
        if !suggestions.isEmpty {
            LotSuggestionRow(suggestions: suggestions) { suggestion in
                startMessage(suggestion.request)
            }
            .disabled(!canAsk)
        }

        // Or choose exactly where a building goes, with its hologram
        // on the lot, for the Builder to build there.
        if session.id == Blueprint.builderID, let placing {
            Menu {
                ForEach(LotItem.Building.allCases, id: \.self) { building in
                    Button(LotSuggestion(.building(building)).title) {
                        placing.request(building)
                    }
                }
            } label: {
                Label("Choose where to build", systemImage: "mappin.and.ellipse")
                    .scaledFont(.footnote)
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .fixedSize()
            .disabled(!canAsk)
        }
    }
}

/// Choosing where a building goes, in place of the conversation while you
/// drag its hologram about the lot: what it is, its name, its size, which
/// way round it stands, what moves aside for it, and Build here, which puts
/// a blueprint down for the Builder to build exactly there.
private struct PlacementBar: View {
    @Environment(ServerConnection.self) private var server
    let placing: Placing

    var body: some View {
        if let placement = placing.placement {
            VStack(alignment: .leading, spacing: 8) {
                header(for: placement)
                TextField("Name it (\(title(of: placement)))", text: name)
                    .textFieldStyle(.roundedBorder)
                sizeControls(for: placement)
                Text(placing.problem ?? placement.whatMoves(on: server.lot))
                    .scaledFont(.footnote)
                    .foregroundStyle(canGoThere(placement) ? Color.secondary : Color.red)
                buttons
            }
        }
    }

    /// What is being placed, with its picture, and how to move it.
    private func header(for placement: Placement) -> some View {
        HStack(spacing: 8) {
            KindPicture(thing: .building(placement.building))
                .frame(width: 48, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text("Where should the \(title(of: placement).lowercased()) go?")
                    .scaledFont(.subheadline, weight: .semibold)
                Text(hint)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    /// How wide and deep it is, and a button to turn it.
    private func sizeControls(for placement: Placement) -> some View {
        HStack(spacing: 12) {
            Stepper("Width \(placement.area.width)", value: width(of: placement), in: 1...LotPlan.largestSide)
                .fixedSize()
            Stepper("Depth \(placement.area.depth)", value: depth(of: placement), in: 1...LotPlan.largestSide)
                .fixedSize()
            Button("Turn", systemImage: "rotate.right") {
                placing.turn(on: server.lot)
            }
            .help("Turn it a quarter round (R)")
        }
        .scaledFont(.footnote)
    }

    /// Cancel, and Build here, which puts the blueprint down.
    private var buttons: some View {
        HStack {
            Button("Cancel", role: .cancel) {
                placing.cancel()
            }
            .keyboardShortcut(.cancelAction)
            Spacer()
            if placing.isSending {
                ProgressView()
                    .controlSize(.small)
            }
            Button("Build here") {
                Task { await placing.build(with: server) }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(!placing.canBuild || server.phase != .live || builderIsWaiting)
        }
    }

    /// The name of the kind of building being placed.
    private func title(of placement: Placement) -> String {
        LotSuggestion(.building(placement.building)).title
    }

    /// Whether it can go where it is, with nothing wrong with the spot.
    private func canGoThere(_ placement: Placement) -> Bool {
        placing.problem == nil && placement.arrangement != nil
    }

    /// What you call it.
    private var name: Binding<String> {
        Binding(
            get: { placing.placement?.name ?? "" },
            set: { placing.rename($0) }
        )
    }

    /// How wide it is, in tiles.
    private func width(of placement: Placement) -> Binding<Int> {
        Binding(
            get: { placement.area.width },
            set: { placing.resize(width: $0, depth: placement.area.depth, on: server.lot) }
        )
    }

    /// How deep it is, in tiles.
    private func depth(of placement: Placement) -> Binding<Int> {
        Binding(
            get: { placement.area.depth },
            set: { placing.resize(width: placement.area.width, depth: $0, on: server.lot) }
        )
    }

    /// How to move it, on this device.
    private var hint: String {
        #if os(macOS)
        return "Drag it, or click a tile, or use the arrow keys. What's in the way moves aside."
        #else
        return "Drag it, or tap a tile. What's in the way moves aside."
        #endif
    }

    /// Whether the Builder is waiting for your answer, and can't be told
    /// to build until you've given it.
    private var builderIsWaiting: Bool {
        server.session(Blueprint.builderID)?.isWaitingForYou == true
    }
}

/// Who you can talk to: a button per character where there's room for them
/// all, and otherwise one button that opens a menu of them, so a long cast
/// still fits on a phone.
private struct CharacterPicker: View {
    let selectedID: String
    let select: (String) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            CharacterButtons(selectedID: selectedID, select: select)
            CompactCharacterPicker(selectedID: selectedID, select: select)
        }
    }
}

/// One button per character, with its avatar if it wears one, showing
/// whether it is working or waiting for you, and whether it left you a
/// missed call.
private struct CharacterButtons: View {
    @Environment(ServerConnection.self) private var server
    @Environment(\.narrator) private var narrator
    let selectedID: String
    let select: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(server.sessionsByName.map(\.session), id: \.id) { session in
                Button {
                    select(session.id)
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(session.statusColor)
                            .frame(width: 8, height: 8)
                        CharacterAvatar(session.avatar, size: 16)
                        Text(session.name)
                        if narrator?.callState(for: session.id).hasMissedCall == true {
                            Image(systemName: "phone.arrow.down.left.fill")
                                .foregroundStyle(.red)
                                .accessibilityLabel("Missed call")
                        }
                    }
                    .scaledFont(.footnote)
                }
                .buttonStyle(.bordered)
                .tint(session.id == selectedID ? Color.accentColor : Color.gray)
                .accessibilityValue(session.statusText)
            }
        }
    }
}

/// The character you're talking to, in one button that opens a menu of
/// everyone and what they're up to. Anyone else waiting for you is counted
/// in an orange badge beside it, so they aren't tucked away in the menu.
private struct CompactCharacterPicker: View {
    @Environment(ServerConnection.self) private var server
    @Environment(\.shirts) private var shirts
    let selectedID: String
    let select: (String) -> Void

    /// Everyone but the one you're talking to who is waiting for you.
    private var othersWaiting: [AgentSession] {
        server.sessions.filter { $0.isWaitingForYou && $0.id != selectedID }
    }

    var body: some View {
        HStack(spacing: 6) {
            if let selected = server.session(selectedBy: selectedID) {
                Menu {
                    Picker("Talk to", selection: Binding(get: { selectedID }, set: { select($0) })) {
                        ForEach(server.sessionsByName, id: \.session.id) { slot, session in
                            CharacterMenuItem(
                                session: session,
                                shirt: shirts[session.id] ?? .shirt(hex: session.color, slot: slot)
                            )
                            .tag(session.id)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(selected.statusColor)
                            .frame(width: 8, height: 8)
                        CharacterAvatar(selected.avatar, size: 16)
                        Text(selected.name)
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .imageScale(.small)
                    }
                    .scaledFont(.footnote)
                }
                .menuStyle(.button)
                .buttonStyle(.bordered)
                .tint(.accentColor)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Talking to \(selected.name)")
                .accessibilityValue(selected.statusText)
                .accessibilityHint("Shows everyone you can talk to")
            }
            if let first = othersWaiting.first {
                Button("\(othersWaiting.count) waiting") {
                    select(first.id)
                }
                .scaledFont(.caption, weight: .bold)
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .fixedSize()
                .accessibilityLabel("\(ListFormatter.localizedString(byJoining: othersWaiting.map(\.name))) \(othersWaiting.count == 1 ? "is" : "are") waiting for you")
                .accessibilityHint("Talks to \(first.name)")
            }
        }
    }
}

/// A character in the menu of everyone: its name, what it is up to, and a
/// symbol for its status in the colour of its shirt, so you can tell who is
/// who as you can on the lot.
private struct CharacterMenuItem: View {
    let session: AgentSession
    /// The character's shirt on the lot.
    let shirt: PlatformColor

    var body: some View {
        Label {
            #if os(macOS)
            // A Mac menu item shows a single line.
            Text("\(session.name) · \(session.statusText)")
            #else
            Text(session.name)
            Text(session.statusText)
            #endif
        } icon: {
            Image(symbol: session.statusSymbol, in: shirt)
        }
        .accessibilityLabel(session.name)
        .accessibilityValue(session.statusText)
    }
}

extension Image {
    /// An SF Symbol drawn in `color` and kept that way. A menu draws the
    /// images in its items as templates, in its own colour, and ignores
    /// `foregroundStyle`, so the colour has to be in the image itself.
    init(symbol name: String, in color: PlatformColor) {
        #if os(macOS)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil) else {
            self.init(systemName: name)
            return
        }
        let image = NSImage(size: symbol.size, flipped: false) { rect in
            symbol.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        image.isTemplate = false
        self.init(nsImage: image)
        #else
        guard let symbol = UIImage(systemName: name) else {
            self.init(systemName: name)
            return
        }
        self.init(uiImage: symbol.withTintColor(color, renderingMode: .alwaysOriginal))
        #endif
    }
}

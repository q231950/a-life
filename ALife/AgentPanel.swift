import ALifeClient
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
    private var unseen: Int { server.log.unseenWhileAway.count }
    private var waiting: [String] { server.sessions.filter { $0.isWaitingForYou }.map { $0.name } }
    private var working: [String] { server.sessions.filter { $0.status == .running }.map { $0.name } }
    /// Who is waiting for the usage limit to reset, and when the first is back.
    private var resting: [AgentSession] {
        server.sessions.filter { $0.resumesAt != nil }.sorted { $0.resumesAt! < $1.resumesAt! }
    }

    private var statusText: String {
        switch server.phase {
        case .needsServer: return "Set a server to meet the characters"
        case .needsToken: return "This server needs its access token. See Settings"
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
                IncomingCallBar(take: take(callFrom:))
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
                    // end up with someone it wasn't meant for.
                    ConversationView(session: session)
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
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            selectedID = id
            isExpanded = true
        }
        narrator?.take(callFrom: id)
    }

    @Environment(\.narrator) private var narrator
    /// Choosing where the Builder builds, if the lot offers it.
    @Environment(Placing.self) private var placing: Placing?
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

/// Auto approve for the character you're talking to: while it's on, its
/// tool calls go ahead without asking you, and show in the conversation as
/// auto approved. Each character has its own, kept on the server.
private struct AutoApproveToggle: View {
    @Environment(ServerConnection.self) private var server
    let session: AgentSession

    var body: some View {
        Toggle("Auto approve", systemImage: session.autoApprove ? "checkmark.shield.fill" : "checkmark.shield",
               isOn: Binding(
                   get: { session.autoApprove },
                   set: { enabled in Task { await session.setAutoApprove(enabled) } }
               ))
            .toggleStyle(.button)
            .buttonStyle(.bordered)
            .tint(session.autoApprove ? .mint : .gray)
            .scaledFont(.footnote)
            .lineLimit(1)
            .fixedSize()
            .disabled(server.phase != .live)
            .accessibilityHint("Lets \(session.name) use its tools without asking you")
    }
}

/// The first character calling you, with how many more are holding after
/// it, and underneath, buttons to decline or take the call. Once none is
/// ringing, the first missed call, from a character that finished a job
/// while you were away, with buttons to decline it or call it back. The
/// buttons sit under the call rather than beside it, so a narrow phone
/// doesn't squeeze them.
private struct IncomingCallBar: View {
    @Environment(ServerConnection.self) private var server
    @Environment(\.narrator) private var narrator
    let take: (String) -> Void

    var body: some View {
        if let calls = narrator?.incomingCalls, let first = calls.first {
            let name = server.sessions.first { $0.id == first.speakerID }?.name ?? first.speakerID
            CallBar(tint: .green, backgroundOpacity: 0.15) {
                Image(systemName: "phone.arrow.down.left.fill")
                    .foregroundStyle(.green)
                    .symbolEffect(.wiggle, options: .repeat(.periodic(delay: 0.6)))
                CallText(title: "Incoming call from \(name)",
                         more: calls.count > 1 ? "\(calls.count - 1) more holding" : nil)
            } buttons: {
                DeclineButton(name: name) { decline(callFrom: first.speakerID) }
                Button {
                    take(first.speakerID)
                } label: {
                    CallButtonLabel(title: "Take", systemImage: "phone.fill")
                }
                .scaledFont(.footnote)
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .accessibilityHint("Plays what \(name) said while you were away")
            }
        } else if let calls = narrator?.missedCalls, let first = calls.first {
            let name = server.sessions.first { $0.id == first.speakerID }?.name ?? first.speakerID
            CallBar(tint: .red, backgroundOpacity: 0.1) {
                Image(systemName: "phone.arrow.down.left.fill")
                    .foregroundStyle(.red)
                CallText(title: "Missed call from \(name)",
                         more: calls.count > 1 ? "\(calls.count - 1) more missed" : nil)
            } buttons: {
                DeclineButton(name: name) { decline(callFrom: first.speakerID) }
                Button {
                    take(first.speakerID)
                } label: {
                    CallButtonLabel(title: "Call back", systemImage: "phone.arrow.up.right.fill")
                }
                .scaledFont(.footnote)
                .buttonStyle(.bordered)
                .tint(.green)
                .accessibilityHint("Plays what \(name) had to say about the job it finished while you were away")
            }
        }
    }

    /// Ends a character's call, ringing or missed, without hearing it or
    /// opening its conversation, so the next one shows. Its notifications go
    /// too: you've dealt with what they were about.
    private func decline(callFrom id: String) {
        narrator?.decline(callFrom: id)
        #if os(iOS)
        PushPermission.removeDelivered(about: id)
        #endif
    }
}

/// The call you took, while the character is telling you what you missed,
/// with a red button underneath to hang up. Hanging up stops it mid-sentence
/// and lets the rest go, and the character goes back to what it was doing;
/// what it says in a job it is on now still calls you once that job is done.
private struct OngoingCallBar: View {
    @Environment(ServerConnection.self) private var server
    @Environment(\.narrator) private var narrator

    var body: some View {
        if let id = narrator?.callInProgress {
            let name = server.sessions.first { $0.id == id }?.name ?? id
            CallBar(tint: .green, backgroundOpacity: 0.15) {
                Image(systemName: "phone.connection.fill")
                    .foregroundStyle(.green)
                    .symbolEffect(.variableColor.iterative, options: .repeating)
                CallText(title: "On a call with \(name)", more: nil)
            } buttons: {
                Button(role: .destructive) {
                    narrator?.endCall(with: id)
                } label: {
                    CallButtonLabel(title: "Hang up", systemImage: "phone.down.fill")
                }
                .scaledFont(.footnote)
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .accessibilityHint("Stops \(name) telling you what you missed")
            }
        }
    }
}

/// The red button that declines a call, ringing or missed.
private struct DeclineButton: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(role: .destructive, action: action) {
            CallButtonLabel(title: "Decline", systemImage: "phone.down.fill")
        }
        .scaledFont(.footnote)
        .buttonStyle(.bordered)
        .tint(.red)
        .accessibilityHint("Ends the call from \(name) without hearing it")
    }
}

/// A call, ringing or missed: who it's from on top, read by VoiceOver as one,
/// and its buttons in a row underneath, sharing the width, each reachable on
/// its own.
private struct CallBar<Caller: View, Buttons: View>: View {
    let tint: Color
    let backgroundOpacity: Double
    @ViewBuilder let caller: Caller
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                caller
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 8) {
                buttons
            }
        }
        .padding(8)
        .background(tint.opacity(backgroundOpacity), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Who's calling, and how many more are holding or were missed after them.
private struct CallText: View {
    let title: String
    let more: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .scaledFont(.footnote, weight: .bold)
            if let more {
                Text(more)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A call button's label, on one line, stretched so the buttons in a row
/// share its width evenly.
private struct CallButtonLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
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

/// One button per character, showing whether it is working or waiting for
/// you, and whether it left you a missed call.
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
                        Text(session.name)
                        if narrator?.hasMissedCall(session.id) == true {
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

extension EnvironmentValues {
    /// Each character's shirt on the lot, by session, for the panel to show
    /// them in. A character missing from it hasn't reached the lot yet.
    @Entry var shirts: [String: PlatformColor] = [:]
    /// Says the characters' lines out loud, and keeps their calls.
    @Entry var narrator: Narrator? = nil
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

/// A character's name and what it is up to, with a dot in the colour of its
/// status.
private struct CharacterStatus: View {
    let session: AgentSession

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(session.statusColor)
                .frame(width: 8, height: 8)
            Text("\(session.name) · \(session.statusText)")
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

/// The conversation with one character.
private struct ConversationView: View {
    @Environment(ServerConnection.self) private var server
    @Environment(\.narrator) private var narrator
    let session: AgentSession
    @State private var draft = ""
    /// The pictures, videos and files to hand over with what you say next.
    @State private var attachments: [PendingAttachment] = []
    /// Whether the files are on their way, which takes a moment.
    @State private var isSending = false
    /// Whether the character's configuration is showing.
    @State private var showsConfiguration = false
    @FocusState private var draftIsFocused: Bool
    /// Choosing where the Builder builds, if the lot offers it.
    @Environment(Placing.self) private var placing: Placing?

    private var isConnected: Bool { server.phase == .live }

    private var prompt: String {
        session.isWaitingForYou ? "Answer \(session.name) first" : "Talk to \(session.name)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                CharacterStatus(session: session)
                Spacer()
                Menu {
                    // Works while it waits for you, or for the usage limit, too.
                    if !server.models.isEmpty {
                        ModelMenu(session: session, options: server.models)
                        Divider()
                    }
                    Button("Configuration", systemImage: "doc.text") {
                        showsConfiguration = true
                    }
                    Button("Start over", systemImage: "arrow.counterclockwise", role: .destructive) {
                        Task { await session.startOver() }
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly)
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(!isConnected)
            }

            if session.conversation.isEmpty {
                Text("Nothing said yet.")
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ConversationHistory(session: session)
            }

            if let error = session.lastError {
                Text(error)
                    .scaledFont(.footnote)
                    .foregroundStyle(.red)
            }

            // What the Builder and the Conservationist can make, to start a
            // request for one.
            let suggestions = LotSuggestion.offered(by: session.id)
            if !suggestions.isEmpty {
                LotSuggestionRow(suggestions: suggestions) { suggestion in
                    draft = suggestion.request
                    draftIsFocused = true
                }
                .disabled(session.isWaitingForYou || !isConnected)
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
                .disabled(session.isWaitingForYou || !isConnected)
            }

            // What you picked to hand over with your next message.
            if !attachments.isEmpty {
                AttachmentChips(attachments: $attachments)
                    .disabled(isSending)
            }

            HStack {
                // Works while the character is busy, too: it answers at its
                // next step. Not while it waits for an answer, though.
                Group {
                    AttachButton(session: session, attachments: $attachments)
                    TextField(prompt, text: $draft)
                        .textFieldStyle(.roundedBorder)
                        .focused($draftIsFocused)
                        .onSubmit(send)
                    Button("Send", systemImage: "paperplane.fill", action: send)
                        .labelStyle(.iconOnly)
                        .disabled(!canSend)
                }
                .disabled(session.isWaitingForYou || isSending)
                // Stopping while it waits withdraws the request, too.
                if session.status == .running || session.isWaitingForYou {
                    Button("Stop", systemImage: "stop.fill") {
                        Task { await session.interrupt() }
                    }
                    .labelStyle(.iconOnly)
                }
            }
            .disabled(!isConnected)
        }
        .sheet(isPresented: $showsConfiguration) {
            ConfigurationView(session: session)
        }
    }

    /// Whether there is anything to send: something said, files, or both.
    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespaces).isEmpty || !attachments.isEmpty
    }

    /// Sends what you said and the files you picked. If they can't be sent,
    /// they're put back, for you to try again.
    private func send() {
        guard canSend, !isSending else { return }
        let text = draft
        let files = attachments
        draft = ""
        attachments = []
        // Something new to do: whatever it rang about can wait.
        narrator?.hangUp(on: session.id)
        isSending = !files.isEmpty // uploading takes a moment
        Task {
            let sent = await session.send(text, attachments: files)
            isSending = false
            guard !sent else { return }
            if draft.isEmpty { draft = text }
            if attachments.isEmpty { attachments = files }
        }
    }
}

/// The model the character runs on, to change it, as a submenu of the more
/// menu: Claude Code's simple names, strongest first, each with the version
/// it stands for and what it's good for, and the agents file's to go back
/// to. A change applies at once if the character is working, or else when it
/// next starts, and every front end sees it.
private struct ModelMenu: View {
    let session: AgentSession
    let options: [ModelOption]

    var body: some View {
        Menu {
            ForEach(options) { option in
                Button {
                    Task { await session.setModel(option.model) }
                } label: {
                    if session.model == option.model {
                        Label(option.displayName, systemImage: "checkmark")
                    } else {
                        Text(option.displayName)
                    }
                    if let description = option.description {
                        Text(description)
                    }
                }
            }
            if session.model != session.fileModel {
                Divider()
                Button("As in the agents file (\(name(of: session.fileModel)))") {
                    Task { await session.setModel(nil) }
                }
            }
        } label: {
            Label("Model: \(session.model == nil ? "Default" : name(of: session.model))", systemImage: "cpu")
        }
    }

    private func name(of model: ClaudeModel?) -> String {
        guard let model else { return "Claude Code's default" }
        return options.first { $0.model == model }?.displayName ?? model.name
    }
}

/// Everything in the conversation so far, oldest first, in a view that
/// scrolls. It follows along as new things arrive, unless you've scrolled up
/// to read, and then offers a way back down.
private struct ConversationHistory: View {
    @Environment(ServerConnection.self) private var server
    let session: AgentSession

    /// How tall the conversation may grow before it scrolls, so the lot
    /// stays in view.
    private let maxHeight: CGFloat = 300
    private let bottomID = "bottom"

    @State private var contentHeight: CGFloat = 0
    @State private var isAtBottom = true
    /// The tool call or request being seen in full, once it's tapped.
    @State private var shownStep: ShownStep?
    /// Where a tapped notification leads, on the iPhone and iPad.
    @Environment(AppRouter.self) private var router: AppRouter?

    /// The row of the reply a tapped notification asked to show, once it is
    /// in this conversation.
    private var requestedRow: String? {
        guard let reply = router?.reply, reply.session == session.id else { return nil }
        let row = ConversationEntry.message(Message(id: reply.message, kind: .agent, speaker: "", text: "")).id
        return session.conversation.contains { $0.id == row } ? row : nil
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(session.conversation) { entry in
                        Group {
                            switch entry {
                            case .message(let message):
                                MessageRow(message: message)
                            case .toolUse(let toolUse):
                                ToolUseRow(toolUse: toolUse) { shownStep = ShownStep(id: entry.id) }
                            case .approval(let approval, let outcome):
                                ApprovalRow(session: session, approval: approval, outcome: outcome, canAnswer: server.phase == .live) {
                                    shownStep = ShownStep(id: entry.id)
                                }
                            case .upload(let upload):
                                UploadRow(session: session, upload: upload) { shownStep = ShownStep(id: entry.id) }
                            }
                        }
                        .id(entry.id)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id(bottomID)
                }
                .padding(.trailing, 4)
            }
            .defaultScrollAnchor(.bottom)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { _, height in
                contentHeight = height
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.visibleRect.maxY >= geometry.contentSize.height - 24
            } action: { _, atBottom in
                isAtBottom = atBottom
            }
            .onChange(of: session.conversation.last) {
                guard isAtBottom else { return }
                withAnimation { proxy.scrollTo(bottomID, anchor: .bottom) }
            }
            .onChange(of: requestedRow, initial: true) { _, row in
                // A tapped notification's reply, from its start, once the
                // conversation has caught up with the server.
                guard let row else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(300)) // let the rows settle
                    withAnimation { proxy.scrollTo(row, anchor: .top) }
                    router?.reply = nil
                }
            }
            .task(id: router?.reply) {
                // A reply that never comes, as after starting over, leaves
                // the conversation at the latest.
                guard let reply = router?.reply else { return }
                try? await Task.sleep(for: .seconds(10))
                if !Task.isCancelled, router?.reply == reply { router?.reply = nil }
            }
            .frame(height: min(max(contentHeight, 20), maxHeight))
            .overlay(alignment: .bottomTrailing) {
                if !isAtBottom {
                    Button(session.isWaitingForYou ? "Answer \(session.name)" : "Latest",
                           systemImage: "arrow.down") {
                        withAnimation { proxy.scrollTo(bottomID, anchor: .bottom) }
                    }
                    .scaledFont(.caption)
                    .buttonStyle(.borderedProminent)
                    .tint(session.isWaitingForYou ? .orange : .accentColor)
                    .padding(4)
                }
            }
        }
        .sheet(item: $shownStep) { step in
            StepDetailView(session: session, entryID: step.id, canAnswer: server.phase == .live)
        }
    }
}

/// Something said in the conversation, in full.
private struct MessageRow: View {
    let message: Message

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(message.shownSpeaker)
                .scaledFont(.caption, weight: .bold)
                .foregroundStyle(message.kind == .user ? Color.accentColor : Color.secondary)
            Text(ShownText.from(message.text))
                .scaledFont(.footnote)
                .foregroundStyle(message.kind == .error ? Color.red : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A tool the character used, in one line. Tap it to see all of it.
private struct ToolUseRow: View {
    let toolUse: ToolUse
    /// Shows the tool call in full.
    let showDetails: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "wrench.and.screwdriver")
            Text(toolUse.toolName).bold()
            Text(ShownText.from(toolUse.input))
                .scaledFont(.caption, design: .monospaced)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .scaledFont(.caption)
        .foregroundStyle(.secondary)
        .contentShape(Rectangle())
        .onTapGesture(perform: showDetails)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows all of it")
        .accessibilityAction { showDetails() }
    }
}

/// A tool call that asked for a yes or no: with the buttons to answer while
/// it waits, and what became of it once it was settled. A long request is
/// cut short; tap it to see all of it.
private struct ApprovalRow: View {
    let session: AgentSession
    let approval: Approval
    /// `nil` while it waits for an answer.
    let outcome: ApprovalOutcome?
    let canAnswer: Bool
    /// Shows the request in full.
    let showDetails: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(outcome == nil ? "\(session.name) wants to use \(approval.toolName)" : "\(session.name) asked to use \(approval.toolName)")
                        .scaledFont(.footnote, weight: .bold)
                    Text(ShownText.from(approval.input))
                        .scaledFont(.caption, design: .monospaced)
                        .lineLimit(outcome == nil ? 6 : 2)
                }
                Spacer()
                if let outcome {
                    Label(outcome.label, systemImage: outcome.systemImage)
                        .scaledFont(.caption, weight: .bold)
                        .foregroundStyle(outcome.color)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: showDetails)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Shows all of it")
            .accessibilityAction { showDetails() }
            if outcome == nil {
                ApprovalButtons(session: session, approval: approval)
                    .disabled(!canAnswer)
            }
        }
        .padding(8)
        .background(
            (outcome == nil ? Color.orange.opacity(0.15) : Color.secondary.opacity(0.08)),
            in: RoundedRectangle(cornerRadius: 8)
        )
    }
}

/// The answers to a request for a yes or no, Allow first, then Deny. They
/// sit under the request, so a long one doesn't squeeze them.
private struct ApprovalButtons: View {
    let session: AgentSession
    let approval: Approval
    /// Called once an answer is on its way.
    var answered: () -> Void = {}

    var body: some View {
        HStack {
            Button("Allow") {
                Task { await session.respond(to: approval, allow: true) }
                answered()
            }
            .buttonStyle(.borderedProminent)
            Button("Deny") {
                Task { await session.respond(to: approval, allow: false) }
                answered()
            }
        }
    }
}

/// A step in the conversation picked to be seen in full, by its entry's id.
private struct ShownStep: Identifiable {
    let id: String
}

/// A step the character took, in full: a tool it used, a request for a yes
/// or no and what became of it, which can be answered here too while it
/// waits, or a file handed over, by you or by the character. It follows the
/// conversation, so an answer given elsewhere shows.
private struct StepDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let session: AgentSession
    /// The step's entry in the conversation.
    let entryID: String
    let canAnswer: Bool

    private var entry: ConversationEntry? {
        session.conversation.first { $0.id == entryID }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if case .toolUse(let toolUse)? = entry {
                        StepInput(title: "\(session.name) used \(toolUse.toolName)", input: toolUse.input)
                    } else if case .approval(let approval, let outcome)? = entry {
                        StepInput(
                            title: outcome == nil ? "\(session.name) wants to use \(approval.toolName)" : "\(session.name) asked to use \(approval.toolName)",
                            input: approval.input
                        )
                        if let outcome {
                            Label(outcome.label, systemImage: outcome.systemImage)
                                .scaledFont(.footnote, weight: .bold)
                                .foregroundStyle(outcome.color)
                        } else {
                            ApprovalButtons(session: session, approval: approval) { dismiss() }
                                .disabled(!canAnswer)
                        }
                    } else if case .upload(let upload)? = entry {
                        UploadDetail(session: session, upload: upload)
                    } else {
                        // Messages are shown in full already; this is one
                        // that went when the character started over.
                        Text("This is no longer in the conversation.")
                            .scaledFont(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(session.name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 320)
        #endif
    }
}

/// What a step was, and its input in full, with a button to copy it as
/// written, Markdown's marks and all. Also shows a text file handed over,
/// without a title.
struct StepInput: View {
    let title: String
    let input: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty {
                Text(title)
                    .scaledFont(.headline)
            }
            if input.isEmpty {
                Text("Nothing more to show.")
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text(ShownText.from(input))
                    .scaledFont(.callout, design: .monospaced)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                Button("Copy", systemImage: "doc.on.doc") { copy(input) }
                    .scaledFont(.footnote)
                    .buttonStyle(.bordered)
            }
        }
    }

    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

extension ApprovalOutcome {
    var label: String {
        switch self {
        case .allowed: return "Allowed"
        case .denied: return "Denied"
        case .autoApproved: return "Auto approved"
        case .withdrawn: return "No longer needed"
        case .unknown: return "Answered"
        }
    }

    var systemImage: String {
        switch self {
        case .allowed: return "checkmark.circle.fill"
        case .denied: return "xmark.circle.fill"
        case .autoApproved: return "checkmark.shield.fill"
        case .withdrawn: return "minus.circle"
        case .unknown: return "circle"
        }
    }

    var color: Color {
        switch self {
        case .allowed: return .green
        case .denied: return .red
        case .autoApproved: return .mint
        default: return .secondary
        }
    }
}

extension ServerConnection {
    /// The session with `id`, or the first one if there's no such session.
    func session(selectedBy id: String?) -> AgentSession? {
        sessions.first { $0.id == id } ?? sessions.first
    }

    /// Everyone you can talk to, in alphabetical order of their names, each
    /// with its slot, its place in the server's order, which its room and
    /// shirt still go by.
    var sessionsByName: [(slot: Int, session: AgentSession)] {
        sessions.enumerated()
            .map { (slot: $0.offset, session: $0.element) }
            .sorted { $0.session.name.localizedStandardCompare($1.session.name) == .orderedAscending }
    }
}

extension AgentSession {
    /// Working, or waiting for you in the middle of its work.
    var isOnTheJob: Bool { status == .running || isWaitingForYou }

    var statusText: String {
        if isWaitingForYou { return "Waiting for you" }
        switch status {
        case .running: return activity.map { "Working: \($0)" } ?? "Working"
        case .terminated: return "Session ended"
        default:
            if let resumesAt { return "Back at \(resumesAt.formatted(date: .omitted, time: .shortened))" }
            return stopReason == .interrupted ? "Stopped" : "Idle"
        }
    }

    var statusColor: Color {
        if isWaitingForYou { return .orange }
        return status == .running ? .green : .secondary
    }

    /// A symbol for the status, for menus, where the symbol is drawn in the
    /// character's shirt colour rather than the status's.
    var statusSymbol: String {
        if isWaitingForYou { return "exclamationmark.circle.fill" }
        if resumesAt != nil { return "hourglass.circle" }
        return status == .running ? "circle.fill" : "circle"
    }
}

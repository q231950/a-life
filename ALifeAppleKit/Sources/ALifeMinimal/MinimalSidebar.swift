import ALifeClient
import ALifeSharedUI
import SwiftUI

/// The list of characters, in two sections: Working, everyone with a job
/// under way (running, stopped to ask you something, or paused by the usage
/// limit), and Idle, everyone else, each in alphabetical order.
///
/// A row only moves when its character starts or finishes work, and only
/// that is animated: waiting for you, the usage limit and everything else a
/// character does change what its row shows, never where it is. The list
/// reads only the connection's `cast`, so it is drawn again only when
/// someone changes section, joins or leaves; each row reads its own
/// character.
///
/// At its foot, the 5-hour usage window (`MinimalUsageRow`); in its toolbar,
/// Talk hands-free, how the connection is getting on while it isn't live, the log, Settings,
/// and on an iPhone, Waiting for you, which is above the conversation
/// everywhere else.
struct MinimalSidebar: View {
    @Environment(ServerConnection.self) private var server
    @Environment(AppModel.self) private var model
    @Environment(\.showSettings) private var showSettings
    @Environment(\.minimalPresentsAsSheets) private var presentsAsSheets

    var body: some View {
        let cast = server.cast
        let _ = Self.printChangesIfAsked()
        List(selection: selection) {
            if !cast.working.isEmpty {
                Section("Working") {
                    ForEach(cast.working, id: \.self) { id in
                        MinimalCharacterRow(id: id)
                            .tag(id)
                    }
                }
            }
            if !cast.idle.isEmpty {
                Section("Idle") {
                    ForEach(cast.idle, id: \.self) { id in
                        MinimalCharacterRow(id: id)
                            .tag(id)
                    }
                }
            }
        }
        // Only a move between the sections, not everything that changes.
        .animation(.default, value: cast.working)
        .animation(.default, value: cast.idle)
        .overlay {
            if cast.working.isEmpty && cast.idle.isEmpty {
                MinimalEmptyCast()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                // While you're asked who you'd like to talk to.
                TalkBarSlot(sessionID: nil)
                MinimalUsageRow()
            }
        }
        .navigationTitle("Characters")
        .toolbar {
            ToolbarItem {
                MinimalConnectionState()
            }
            if presentsAsSheets {
                ToolbarItem(placement: .primaryAction) {
                    WaitingForYouButton()
                }
            }
            ToolbarItem(placement: .primaryAction) {
                HandsFreeTalkButton()
            }
            ToolbarItem {
                MinimalLogButton()
            }
            ToolbarItem {
                if let showSettings {
                    Button("Settings", systemImage: "gearshape") { showSettings() }
                }
            }
        }
    }

    /// Who you picked, as the `AppModel` has it, so picking someone here
    /// clears their missed call and notifications, and a notification or
    /// Siri opening someone picks them here.
    private var selection: Binding<String?> {
        Binding(get: { model.selectedID }, set: { model.select($0) })
    }
}

/// What the list says while it has nobody in it, by how the connection is
/// getting on: there's no server yet, it wants a device token, it is
/// connecting, or it is connected and there's no one there.
struct MinimalEmptyCast: View {
    @Environment(ServerConnection.self) private var server
    @Environment(\.showSettings) private var showSettings

    var body: some View {
        switch server.phase {
        case .needsServer:
            ContentUnavailableView {
                Label("Set a server to meet the characters", systemImage: "server.rack")
            } description: {
                Text("The characters live on your a-life-server. Put its address in Settings.")
            } actions: {
                settingsButton
            }
        case .needsToken:
            ContentUnavailableView {
                Label("This server needs a device token", systemImage: "key")
            } description: {
                Text("Run add-device on the server, and paste the token it prints in Settings.")
            } actions: {
                settingsButton
            }
        case .live:
            ContentUnavailableView {
                Label("There's no one here", systemImage: "person.2")
            } description: {
                Text("This server has no characters. They come from its agents file.")
            } actions: {
                settingsButton
            }
        case .reconnecting(let reason):
            ContentUnavailableView {
                Label("Connecting…", systemImage: "antenna.radiowaves.left.and.right")
            } description: {
                Text(reason)
            } actions: {
                settingsButton
            }
        case .disconnected, .connecting:
            ContentUnavailableView {
                Label("Connecting…", systemImage: "antenna.radiowaves.left.and.right")
            } description: {
                ProgressView()
            }
        }
    }

    @ViewBuilder
    private var settingsButton: some View {
        if let showSettings {
            Button("Settings") { showSettings() }
        }
    }
}

/// How the connection is getting on, in a few words, while it isn't live and
/// there are characters in the list: "Reconnecting…", with why when you hover
/// over it. With nobody in the list, the list says so itself
/// (`MinimalEmptyCast`).
struct MinimalConnectionState: View {
    @Environment(ServerConnection.self) private var server

    var body: some View {
        if !server.sessions.isEmpty, let state = connectionState {
            Label(state.text, systemImage: "antenna.radiowaves.left.and.right.slash")
                .labelStyle(.titleAndIcon)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
                .help(state.reason ?? state.text)
                .accessibilityLabel(state.reason.map { "\(state.text) \($0)" } ?? state.text)
        }
    }

    /// What to say, and why, or `nil` while it is live.
    private var connectionState: (text: String, reason: String?)? {
        switch server.phase {
        case .live: return nil
        case .reconnecting(let reason): return ("Reconnecting…", reason)
        case .connecting, .disconnected: return ("Connecting…", nil)
        case .needsServer: return ("Not connected", "Set a server in Settings.")
        case .needsToken: return ("Not connected", "This server needs a device token. See Settings.")
        }
    }
}

/// Opens the log of what the characters have been up to, with a badge
/// counting what they did while you were away that you haven't seen. It
/// reads the log's kept count, not its entries, so something new in the log
/// only draws it again when the count changes.
struct MinimalLogButton: View {
    @Environment(ServerConnection.self) private var server
    @Environment(AppModel.self) private var model

    var body: some View {
        let unseen = server.log.unseenWhileAwayCount
        Button("Log", systemImage: "list.bullet.rectangle") {
            model.showsLog = true
        }
        .badge(unseen)
        .help("What the characters have been up to")
        .accessibilityValue(unseen == 0 ? "Nothing new" : "\(unseen) new")
    }
}

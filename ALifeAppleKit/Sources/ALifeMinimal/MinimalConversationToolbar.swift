import ALifeClient
import ALifeSharedUI
import SwiftUI

/// The conversation's toolbar: Talk (⌘T), Stop, Helpers on a Mac and an iPad, and More
/// with the model, Auto approve, Start over and, on an iPhone, Helpers. All
/// are always there, so the toolbar doesn't shift as the character starts
/// and stops; each reads only what it needs, in a view of its own.
struct MinimalConversationToolbar: ToolbarContent {
    let session: AgentSession

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            TalkButton(session: session)
        }
        ToolbarItem(placement: .primaryAction) {
            MinimalStopButton(session: session)
        }
        ToolbarItem(placement: .primaryAction) {
            MinimalHelpersToolbarButton(session: session)
        }
        ToolbarItem(placement: .primaryAction) {
            MinimalMoreMenu(session: session)
        }
    }
}

/// Helpers in the conversation's toolbar, on a Mac and an iPad, where the
/// helpers open as a popover from it. On an iPhone there isn't room, and
/// it is in More instead.
struct MinimalHelpersToolbarButton: View {
    @Environment(\.minimalPresentsAsSheets) private var presentsAsSheets
    let session: AgentSession

    var body: some View {
        if !presentsAsSheets {
            HelpersButton(session: session, place: .conversation)
                .modifier(HelpersPopover(sessionID: session.id, place: .conversation))
        }
    }
}

/// Stops the character, while it has a job under way: running, stopped to
/// ask you something (which withdraws the request), or paused by the usage
/// limit (which calls off its carrying on when the limit resets).
struct MinimalStopButton: View {
    @Environment(ServerConnection.self) private var server
    let session: AgentSession

    var body: some View {
        let _ = Self.printChangesIfAsked()
        Button("Stop", systemImage: "stop.fill") {
            Task { await session.interrupt() }
        }
        .keyboardShortcut(".", modifiers: .command)
        .disabled(!session.hasJobUnderWay || server.phase != .live)
        .help("Stop \(session.name) (⌘.)")
    }
}

/// The More menu: the model the character runs on, Auto approve, its
/// Configuration and Choose avatar, which open as sheets, and Start over, and on an iPhone, Helpers. The model and Auto approve work while
/// it waits for you, or for the usage limit, too.
struct MinimalMoreMenu: View {
    @Environment(ServerConnection.self) private var server
    let session: AgentSession
    /// Whether the character's configuration is showing.
    @State private var showsConfiguration = false
    /// Whether the avatars to choose from are showing.
    @State private var showsAvatars = false

    var body: some View {
        let _ = Self.printChangesIfAsked()
        Menu {
            MinimalMoreHelpersItem(session: session)
            if !server.models.isEmpty {
                ModelMenu(session: session, options: server.models)
            }
            Toggle("Auto approve", systemImage: "checkmark.shield", isOn: session.autoApproveIsOn)
            Divider()
            Button("Configuration", systemImage: "doc.text") {
                showsConfiguration = true
            }
            Button("Choose avatar", systemImage: "face.smiling") {
                showsAvatars = true
            }
            Button("Start over", systemImage: "arrow.counterclockwise", role: .destructive) {
                Task { await session.startOver() }
            }
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
        .disabled(server.phase != .live)
        .sheet(isPresented: $showsConfiguration) {
            ConfigurationView(session: session)
        }
        .sheet(isPresented: $showsAvatars) {
            AvatarPickerView(agentName: session.name)
        }
    }
}

/// Helpers in the More menu, on an iPhone, with how many are out: "Helpers
/// (2)". A view of its own, so the menu isn't drawn again as helpers go
/// out and come back.
struct MinimalMoreHelpersItem: View {
    @Environment(AppModel.self) private var model
    @Environment(\.minimalPresentsAsSheets) private var presentsAsSheets
    let session: AgentSession

    var body: some View {
        if presentsAsSheets {
            let helpers = session.helpers
            let title: String = helpers.outCount > 0 ? "Helpers (\(helpers.outCount))" : "Helpers"
            Button(title, systemImage: "person.2") {
                _ = model.showHelpers(of: session.id, from: .conversation)
            }
            .disabled(helpers.ids.isEmpty)
            Divider()
        }
    }
}

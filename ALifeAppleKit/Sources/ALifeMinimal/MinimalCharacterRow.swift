import ALifeClient
import ALifeSharedUI
import SwiftUI

/// A character in the list, by its session id: its name by its avatar, in
/// its shirt's colour, or by a dot in that colour if it wears none, what it
/// is up to under it, and marks for what you'd want to know at a glance,
/// all in place, so the row never moves for them.
///
/// It finds its own character, and reads only what it shows, so it is drawn
/// again when that character's name, status or helpers change, and not for
/// anyone else's, nor for its conversation or how full its session is.
struct MinimalCharacterRow: View {
    @Environment(ServerConnection.self) private var server
    let id: String

    var body: some View {
        // The server's order, which only changes when someone joins or
        // leaves, gives the character its slot, for its spare shirt.
        let sessions = server.sessions
        if let slot = sessions.firstIndex(where: { $0.id == id }) {
            MinimalCharacterRowContent(session: sessions[slot], slot: slot)
        }
    }
}

/// What a row shows of its character, with Stop and Auto approve on a swipe
/// and in its context menu, and Helpers in its context menu too.
struct MinimalCharacterRowContent: View {
    let session: AgentSession
    /// Its place in the server's order, which its spare shirt goes by.
    let slot: Int

    var body: some View {
        let _ = Self.printChangesIfAsked()
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.name)
                            .scaledFont(.body)
                        Text(session.statusText)
                            .scaledFont(.subheadline)
                            .foregroundStyle(statusStyle)
                            .lineLimit(1)
                    }
                } icon: {
                    CharacterAvatar(session.avatar) {
                        ShirtDot(hex: session.color, slot: slot)
                    }
                    .foregroundStyle(Color.shirt(hex: session.color, slot: slot))
                    .frame(width: 22, height: 22)
                }
                Spacer(minLength: 0)
                marker
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(session.name)
            .accessibilityValue(session.statusText)
            // In place of the ringing handset: its call, read on its own,
            // so a call changing draws this and nothing else.
            MinimalCallBadge(id: session.id)
            // In place of the sheep: how many helpers are out, which opens
            // them without picking the character.
            HelpersButton(session: session, place: .list)
        }
        // The helpers open from the whole row, so they have somewhere to
        // point at whether they were opened from the count or the menu.
        .modifier(HelpersPopover(sessionID: session.id, place: .list))
        .contextMenu {
            MinimalRowActions(session: session, inMenu: true)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            MinimalRowActions(session: session, inMenu: false)
        }
    }

    /// Orange while it waits for your answer; an hourglass, never orange,
    /// while it waits for the usage limit to reset, since that needs nothing
    /// from you.
    @ViewBuilder
    private var marker: some View {
        if session.isWaitingForYou {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.orange)
        } else if session.isPausedByUsageLimit {
            Image(systemName: "hourglass.circle")
                .foregroundStyle(.secondary)
        }
    }

    private var statusStyle: Color {
        session.isWaitingForYou ? .orange : .secondary
    }
}

/// A character calling you, as a green phone, because it finished a job
/// you didn't have open and has something you didn't hear; or a missed
/// call, a grey one, as quiet as on the lot, because it finished one while
/// you were away. Opening its conversation clears a missed call. It reads
/// only that character's `CallState`, so someone else's call doesn't draw
/// it again.
struct MinimalCallBadge: View {
    @Environment(AppModel.self) private var model
    let id: String

    var body: some View {
        let call = model.narrator.callState(for: id)
        if call.isCalling {
            Image(systemName: "phone.fill")
                .foregroundStyle(.green)
                .accessibilityLabel("Calling you")
                .help("Calling you")
        } else if call.hasMissedCall {
            Image(systemName: "phone.arrow.down.left")
                .foregroundStyle(.secondary)
                .accessibilityLabel("Missed call")
                .help("Missed call")
        }
    }
}

/// What can be done to a character from its row: Stop, while it has a job
/// under way (which, while it is paused by the usage limit, calls off its
/// carrying on), Auto approve on or off, and in the context menu, Helpers,
/// while it has sent any off in this conversation. A view of its own, so the
/// row doesn't read what only these need.
struct MinimalRowActions: View {
    @Environment(ServerConnection.self) private var server
    @Environment(AppModel.self) private var model
    let session: AgentSession
    /// Whether it is the context menu, rather than a swipe.
    let inMenu: Bool

    var body: some View {
        let isLive = server.phase == .live
        if session.hasJobUnderWay {
            // Not destructive on a swipe, which would take the row away
            // as if it had been deleted.
            Button("Stop", systemImage: "stop.fill", role: inMenu ? .destructive : nil) {
                Task { await session.interrupt() }
            }
            .tint(.red)
            .disabled(!isLive)
        }
        if inMenu {
            Toggle("Auto approve", systemImage: "checkmark.shield", isOn: session.autoApproveIsOn)
                .disabled(!isLive)
            if !session.helpers.ids.isEmpty {
                Divider()
                Button("Helpers", systemImage: "person.2") {
                    _ = model.showHelpers(of: session.id, from: .list)
                }
            }
        } else {
            let title: String = session.autoApprove ? "Ask First" : "Auto Approve"
            Button(title, systemImage: session.autoApprove ? "hand.raised" : "checkmark.shield") {
                let enabled = !session.autoApprove
                Task { await session.setAutoApprove(enabled) }
            }
            .tint(.mint)
            .disabled(!isLive)
        }
    }
}

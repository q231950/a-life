import ALifeClient
import ALifeSharedUI
import SwiftUI

/// A character in the list, by its session id: its name by a dot in its
/// shirt's colour, what it is up to under it, and marks for what you'd want
/// to know at a glance, all in place, so the row never moves for them.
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

/// What a row shows of its character.
struct MinimalCharacterRowContent: View {
    let session: AgentSession
    /// Its place in the server's order, which its spare shirt goes by.
    let slot: Int

    var body: some View {
        let _ = Self.printChangesIfAsked()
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
                Circle()
                    .fill(shirt)
                    .frame(width: 10, height: 10)
            }
            Spacer(minLength: 0)
            marker
            if !session.subagents.isEmpty {
                // In place of the sheep: how many helpers are out.
                Label("\(session.subagents.count)", systemImage: "person.2")
                    .scaledFont(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(session.name)
        .accessibilityValue(accessibilityValue)
    }

    /// Orange while it waits for your answer; an hourglass, never orange,
    /// while it waits for the usage limit to reset, since that needs nothing
    /// from you.
    @ViewBuilder
    private var marker: some View {
        if session.isWaitingForYou {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
        } else if session.isPausedByUsageLimit {
            Image(systemName: "hourglass.circle")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    private var statusStyle: Color {
        session.isWaitingForYou ? .orange : .secondary
    }

    /// The character's shirt, as on the lot: its own colour, or the spare
    /// one for its slot.
    private var shirt: Color {
        let shirt = PlatformColor.shirt(hex: session.color, slot: slot)
        #if os(macOS)
        return Color(nsColor: shirt)
        #else
        return Color(uiColor: shirt)
        #endif
    }

    private var accessibilityValue: String {
        let helpers = session.subagents.count
        guard helpers > 0 else { return session.statusText }
        return "\(session.statusText), \(helpers == 1 ? "1 helper" : "\(helpers) helpers") out"
    }
}

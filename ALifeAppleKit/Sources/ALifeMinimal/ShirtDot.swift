import ALifeClient
import ALifeSharedUI
import SwiftUI

/// A small dot in a character's shirt colour, so a character looks the same
/// in every row and sheet, and on the lot.
struct ShirtDot: View {
    /// The colour the server gives the character, as `#RRGGBB`, if any.
    let hex: String?
    /// The character's place in the server's order, which its spare shirt
    /// goes by.
    let slot: Int
    var size: CGFloat = 10

    var body: some View {
        Circle()
            .fill(Color.shirt(hex: hex, slot: slot))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The shirt dot of the character with session id `id`, which finds its
/// slot in the server's order itself. That order only changes when someone
/// joins or leaves.
struct CharacterShirtDot: View {
    @Environment(ServerConnection.self) private var server
    let id: String
    var size: CGFloat = 10

    var body: some View {
        let sessions = server.sessions
        if let slot = sessions.firstIndex(where: { $0.id == id }) {
            ShirtDot(hex: sessions[slot].color, slot: slot, size: size)
        }
    }
}

extension Color {
    /// A character's shirt, as on the lot: its own colour, or the spare one
    /// for its slot.
    static func shirt(hex: String?, slot: Int) -> Color {
        let shirt = PlatformColor.shirt(hex: hex, slot: slot)
        #if os(macOS)
        return Color(nsColor: shirt)
        #else
        return Color(uiColor: shirt)
        #endif
    }
}

extension ServerConnection {
    /// Each character's shirt, by session id, for the log to show them in.
    var shirtsBySession: [String: PlatformColor] {
        Dictionary(sessions.enumerated().map { slot, session in
            (session.id, PlatformColor.shirt(hex: session.color, slot: slot))
        }, uniquingKeysWith: { first, _ in first })
    }
}

import ALifeClient
import SwiftUI

#if os(macOS)
/// The View menu's Waiting for You (⌘⇧A), which opens everyone waiting for
/// your answer, and Helpers (⌘⇧H), which opens the helpers of the
/// character whose conversation is open, next to the interface items. Each
/// sets what's open in the `AppModel`, and Minimal opens it as a popover
/// from its toolbar. They do nothing while the lot shows, which has neither.
struct MinimalCommands: Commands {
    let server: ServerConnection
    let model: AppModel
    /// Whether Minimal is the interface showing.
    let isShowing: Bool

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Section {
                WaitingForYouMenuItem(server: server, model: model, isShowing: isShowing)
                HelpersMenuItem(server: server, model: model, isShowing: isShowing)
            }
        }
    }
}

/// Waiting for You in the View menu, on while anyone is waiting for your
/// answer. A view of its own, so it follows the count as it changes.
private struct WaitingForYouMenuItem: View {
    let server: ServerConnection
    let model: AppModel
    let isShowing: Bool

    var body: some View {
        Button("Waiting for You") {
            model.showsWaitingForYou = true
        }
        .keyboardShortcut("a", modifiers: [.command, .shift])
        .disabled(!isShowing || server.cast.waitingCount == 0)
    }
}

/// Helpers in the View menu, on while the character whose conversation is
/// open has sent any off in this conversation.
private struct HelpersMenuItem: View {
    let server: ServerConnection
    let model: AppModel
    let isShowing: Bool

    var body: some View {
        Button("Helpers") {
            if let id = model.selectedID {
                _ = model.showHelpers(of: id, from: .conversation)
            }
        }
        .keyboardShortcut("h", modifiers: [.command, .shift])
        .disabled(!isShowing || !hasHelpers)
    }

    private var hasHelpers: Bool {
        guard let id = model.selectedID, let session = server.session(id) else { return false }
        return !session.helpers.ids.isEmpty
    }
}
#endif

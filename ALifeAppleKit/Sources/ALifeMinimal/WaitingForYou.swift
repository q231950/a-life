import ALifeClient
import ALifeSharedUI
import SwiftUI

/// Opens Waiting for you: everyone waiting for your answer, with what each
/// is asking, wherever they are in the list. It counts them in a badge, and
/// is always there, so the toolbar doesn't shift, but does nothing while
/// nobody is waiting. Characters paused by the usage limit aren't counted:
/// they don't need you.
///
/// On a Mac and an iPad the list opens as a popover from it; on an iPhone,
/// as a sheet from the root of the interface (`MinimalSheets`). It reads
/// only how many are waiting.
struct WaitingForYouButton: View {
    @Environment(ServerConnection.self) private var server
    @Environment(AppModel.self) private var model
    @Environment(\.minimalPresentsAsSheets) private var presentsAsSheets

    var body: some View {
        let _ = Self.printChangesIfAsked()
        let count = server.cast.waitingCount
        Button {
            model.showsWaitingForYou = true
        } label: {
            Label("Waiting for You", systemImage: "exclamationmark.bubble")
        }
        .badge(count)
        .disabled(count == 0)
        .help("Who is waiting for your answer")
        .accessibilityLabel(count == 0 ? "Waiting for you: nobody" : "Waiting for you: \(count)")
        .popover(isPresented: showsPopover) {
            WaitingForYouList(inSheet: false)
        }
    }

    /// Open as a popover, where it isn't a sheet.
    private var showsPopover: Binding<Bool> {
        let model = model
        let presentsAsSheets = presentsAsSheets
        return Binding(
            get: { !presentsAsSheets && model.showsWaitingForYou },
            set: { model.showsWaitingForYou = $0 }
        )
    }
}

/// Everyone waiting for your answer, in the list's alphabetical order, each
/// with what it is asking. Tap one to go to its conversation, at the
/// request, which is where to answer it: one line of a command isn't enough
/// to say yes to.
///
/// Characters come and go as they start and stop waiting, and the rest
/// don't move. Once nobody is left, it says so, and closes itself a moment
/// later; never while it still lists anyone. It reads only who is waiting,
/// and each row its own character.
struct WaitingForYouList: View {
    @Environment(ServerConnection.self) private var server
    @Environment(AppModel.self) private var model
    @Environment(\.requestedReply) private var requestedReply
    /// Whether it is in a sheet, with Done, rather than a popover.
    let inSheet: Bool
    #if os(macOS)
    /// The row the arrow keys have got to, which Return opens.
    @State private var highlighted: String?
    #endif

    var body: some View {
        let _ = Self.printChangesIfAsked()
        let waiting = server.cast.waiting
        content(waiting)
            .task(id: waiting.isEmpty) {
                guard waiting.isEmpty else { return }
                try? await Task.sleep(for: .milliseconds(1500))
                if !Task.isCancelled { model.showsWaitingForYou = false }
            }
    }

    @ViewBuilder
    private func content(_ waiting: [String]) -> some View {
        #if os(macOS)
        VStack(spacing: 0) {
            Text("Waiting for You")
                .scaledFont(.headline)
                .frame(maxWidth: .infinity)
                .padding(10)
            Divider()
            list(waiting)
        }
        .frame(width: 380, height: 320)
        #else
        NavigationStack {
            list(waiting)
                .navigationTitle("Waiting for You")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if inSheet {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { model.showsWaitingForYou = false }
                        }
                    }
                }
        }
        .frame(minWidth: inSheet ? nil : 360, minHeight: inSheet ? nil : 320)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCompactAdaptation(.sheet)
        #endif
    }

    @ViewBuilder
    private func list(_ waiting: [String]) -> some View {
        if waiting.isEmpty {
            ContentUnavailableView {
                Label("Nobody's waiting for you", systemImage: "checkmark.circle")
            } description: {
                Text("Everyone has what they need from you.")
            }
        } else {
            #if os(macOS)
            List(selection: $highlighted) {
                rows(waiting)
            }
            .onKeyPress(.return) {
                guard let highlighted else { return .ignored }
                open(highlighted)
                return .handled
            }
            #else
            List {
                rows(waiting)
            }
            #endif
        }
    }

    private func rows(_ waiting: [String]) -> some View {
        ForEach(waiting, id: \.self) { id in
            Button {
                open(id)
            } label: {
                WaitingForYouRow(id: id)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .tag(id)
        }
    }

    /// Closes the list, and opens the conversation with the character with
    /// `id` at its oldest request, as the world's "Answer the Builder" does.
    /// Opening it clears its notifications too, as from the list.
    private func open(_ id: String) {
        model.showsWaitingForYou = false
        model.select(id)
        if let request = server.session(id)?.pendingApprovals.first {
            requestedReply.wrappedValue = RequestedReply(
                session: id,
                entry: ConversationEntry.approval(request, outcome: nil).id
            )
        }
    }
}

/// A character waiting for you, by session id: its dot and name, and what
/// it is asking, "Run Bash: swift test and 2 more". It reads only its own
/// character, so another being answered doesn't draw it again.
struct WaitingForYouRow: View {
    @Environment(ServerConnection.self) private var server
    let id: String

    var body: some View {
        let _ = Self.printChangesIfAsked()
        if let session = server.session(id) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.name)
                        .scaledFont(.body)
                    Text(session.waitingRequestText ?? "Waiting for you")
                        .scaledFont(.subheadline)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
            } icon: {
                CharacterShirtDot(id: id)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(session.name), \(session.waitingRequestText ?? "waiting for you")")
            .accessibilityHint("Opens the conversation at the request")
        }
    }
}

import Accessibility
import ALifeClient
import ALifeSharedUI
import SwiftUI

/// Opens a character's helpers: in its row, how many are out (`person.2`
/// and a number, in place of the sheep, and only while any are), and in its
/// conversation, a Helpers toolbar button with the count out as a badge,
/// always there so the toolbar doesn't shift, but doing nothing until the
/// character has sent one off in this conversation.
///
/// It reads only the character's `HelperRoster`, so helpers going out and
/// coming back draw it again, and nothing else does.
struct HelpersButton: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession
    /// Where it is, which is also where the helpers open from.
    let place: ShownHelpers.Place

    var body: some View {
        let _ = Self.printChangesIfAsked()
        let helpers = session.helpers
        switch place {
        case .list:
            if helpers.outCount > 0 {
                // Borderless, so tapping it doesn't pick the row.
                Button(action: open) {
                    Label("\(helpers.outCount)", systemImage: "person.2")
                        .scaledFont(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .buttonStyle(.borderless)
                .help("Shows what they were sent to do")
                .accessibilityLabel(helpers.outCount == 1 ? "1 helper out" : "\(helpers.outCount) helpers out")
                .accessibilityHint("Shows what they were sent to do")
            }
        case .conversation:
            Button("Helpers", systemImage: "person.2", action: open)
                .badge(helpers.outCount)
                .disabled(helpers.ids.isEmpty)
                .help("What \(session.name)'s helpers were sent to do")
                .accessibilityLabel("Helpers, \(helpers.outCount) out")
        }
    }

    private func open() {
        _ = model.showHelpers(of: session.id, from: place)
    }
}

/// Opens a character's helpers as a popover from the view it is put on, on
/// a Mac and an iPad, when they were opened from `place`. On an iPhone they
/// open as a sheet instead (`MinimalSheets`).
struct HelpersPopover: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.minimalPresentsAsSheets) private var presentsAsSheets
    let sessionID: String
    let place: ShownHelpers.Place

    func body(content: Content) -> some View {
        content
            .popover(isPresented: isPresented) {
                HelpersView(sessionID: sessionID, inSheet: false)
            }
    }

    private var isPresented: Binding<Bool> {
        let model = model
        let shown = ShownHelpers(sessionID: sessionID, place: place)
        let presentsAsSheets = presentsAsSheets
        return Binding(
            get: { !presentsAsSheets && model.shownHelpers == shown },
            set: { isPresented in
                // Only this one's closing: the helpers may be open from
                // somewhere else by now.
                if !isPresented, model.shownHelpers == shown { model.shownHelpers = nil }
            }
        )
    }
}

/// A character's helpers in this conversation, in a stack: the list of them
/// to pick one from (`HelperPicker`), and each one's page (`HelperPage`)
/// pushed over it. With exactly one helper out, or none out and one back, it
/// opens straight to that one (`HelperRoster.start`), over the list if there
/// are others to go back to.
///
/// It reads only the character's `HelperRoster`, and never closes by
/// itself: once the conversation starts over, it says there are no helpers
/// until you close it.
struct HelpersView: View {
    @Environment(ServerConnection.self) private var server
    let sessionID: String
    /// Whether it is in a sheet, with Done, rather than a popover.
    let inSheet: Bool

    var body: some View {
        if let session = server.session(sessionID) {
            HelpersStack(session: session, inSheet: inSheet)
        } else {
            NoHelpers()
                #if os(macOS)
                .frame(width: 380, height: 400)
                #endif
        }
    }
}

/// The stack of `HelpersView`, for a character that is there.
struct HelpersStack: View {
    let session: AgentSession
    let inSheet: Bool
    /// The helper whose page is the stack's root, while it is the only one;
    /// `nil` while the list is the root.
    @State private var rootHelper: String?
    /// The helpers' pages pushed over the root, by id.
    @State private var path: [String]

    init(session: AgentSession, inSheet: Bool) {
        self.session = session
        self.inSheet = inSheet
        // What opens is decided once, as it opens; after that nothing swaps
        // a page for another by itself.
        switch session.helpers.start {
        case .helper(let id, overPicker: false):
            _rootHelper = State(initialValue: id)
            _path = State(initialValue: [])
        case .helper(let id, overPicker: true):
            _rootHelper = State(initialValue: nil)
            _path = State(initialValue: [id])
        case .picker, nil:
            _rootHelper = State(initialValue: nil)
            _path = State(initialValue: [])
        }
    }

    var body: some View {
        let _ = Self.printChangesIfAsked()
        stack
            .onChange(of: session.helpers.ids.count) { _, count in
                // Another went out while the only one's page was open: the
                // page stays, with a way back to the list of them.
                if let rootHelper, count > 1 {
                    path = [rootHelper]
                    self.rootHelper = nil
                }
            }
    }

    @ViewBuilder
    private var stack: some View {
        #if os(macOS)
        // A popover on a Mac has no toolbar for a navigation stack's back
        // button, so it has a header of its own, with ⌘[ to go back.
        VStack(spacing: 0) {
            HStack {
                if !path.isEmpty {
                    Button("Helpers", systemImage: "chevron.backward") {
                        path.removeLast()
                    }
                    .keyboardShortcut("[", modifiers: .command)
                    .buttonStyle(.borderless)
                }
                Spacer()
            }
            .overlay {
                Text(title)
                    .scaledFont(.headline)
                    .lineLimit(1)
                    .padding(.horizontal, 90)
            }
            .padding(10)
            Divider()
            if let id = path.last {
                page(id)
            } else {
                root
            }
        }
        .frame(width: 380, height: 400)
        #else
        NavigationStack(path: $path) {
            root
                .navigationDestination(for: String.self) { id in
                    page(id)
                }
        }
        .frame(minWidth: inSheet ? nil : 380, minHeight: inSheet ? nil : 420)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCompactAdaptation(.sheet)
        #endif
    }

    /// The list, or the only helper's page.
    @ViewBuilder
    private var root: some View {
        if let rootHelper {
            page(rootHelper)
        } else {
            HelperPicker(session: session, open: { path.append($0) })
                .modifier(HelpersChrome(title: title, inSheet: inSheet))
        }
    }

    private func page(_ id: String) -> some View {
        HelperPage(session: session, helperID: id)
            .modifier(HelpersChrome(title: session.helpers.helper(id)?.task ?? "Helper", inSheet: inSheet))
    }

    /// "Builder's Helpers".
    private var title: String {
        "\(session.name)'s Helpers"
    }
}

/// The title and Done of a view in the helpers' stack on an iPhone and an
/// iPad; on a Mac, the stack's header has the title.
struct HelpersChrome: ViewModifier {
    @Environment(AppModel.self) private var model
    let title: String
    let inSheet: Bool

    func body(content: Content) -> some View {
        #if os(macOS)
        content
        #else
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if inSheet {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { model.shownHelpers = nil }
                    }
                }
            }
        #endif
    }
}

/// What the helpers say once the conversation has none, as after starting
/// over.
struct NoHelpers: View {
    var body: some View {
        ContentUnavailableView {
            Label("No helpers in this conversation", systemImage: "person.2")
        } description: {
            Text("Helpers a character sends off show up here, out and back.")
        }
    }
}

/// A character's helpers in this conversation, out and back alike, in the
/// order they were sent off: a new one is added at the bottom, and one
/// coming back changes its mark in place, so nothing ever moves. Pick one to
/// see its page.
struct HelperPicker: View {
    let session: AgentSession
    /// Opens the page of the helper with this id.
    let open: (String) -> Void
    #if os(macOS)
    /// The row the arrow keys have got to, which Return opens.
    @State private var highlighted: String?
    #endif

    var body: some View {
        let _ = Self.printChangesIfAsked()
        let helpers = session.helpers
        if helpers.ids.isEmpty {
            NoHelpers()
        } else {
            #if os(macOS)
            List(selection: $highlighted) {
                ForEach(helpers.ids, id: \.self) { id in
                    if let helper = helpers.helper(id) {
                        Button {
                            open(id)
                        } label: {
                            HelperRow(helper: helper)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .tag(id)
                    }
                }
            }
            .onKeyPress(.return) {
                guard let highlighted else { return .ignored }
                open(highlighted)
                return .handled
            }
            #else
            List {
                ForEach(helpers.ids, id: \.self) { id in
                    if let helper = helpers.helper(id) {
                        NavigationLink(value: id) {
                            HelperRow(helper: helper)
                        }
                    }
                }
            }
            #endif
        }
    }
}

/// A helper in the list: what it was sent to do, and under it whether it is
/// out ("Out for 4 min", with a small spinner) or back. It reads only its
/// own helper, so one coming back draws its own row again, and no other.
struct HelperRow: View {
    let helper: HelperRoster.Helper

    var body: some View {
        let _ = Self.printChangesIfAsked()
        VStack(alignment: .leading, spacing: 2) {
            Text(helper.task)
                .scaledFont(.body)
                .lineLimit(2)
            HelperOutOrBack(helper: helper)
                .scaledFont(.subheadline)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Whether a helper is out, and for how long where it was seen going, or
/// back: "Out for 4 min" with a small spinner, or "Back" with the log's
/// symbol for a helper reporting back. "Back" rather than "Done", since
/// nobody can tell one that finished from one called back. Out and back are
/// always said in words, too.
struct HelperOutOrBack: View {
    let helper: HelperRoster.Helper

    var body: some View {
        if helper.isOut {
            // Brought up to date once a minute, on its own.
            TimelineView(.everyMinute) { context in
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(helper.timeOut(at: context.date).map { "Out for \($0)" } ?? "Out")
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(helper.spokenTimeOut(at: context.date).map { "Out for \($0)" } ?? "Out")
            }
        } else {
            Label("Back", systemImage: "arrow.down.left.circle")
        }
    }
}

/// One helper's page: what it was sent to do, in full; who sent it; whether
/// it is out or back, and when it went and came back where that was seen;
/// Show in the conversation, where the character usually says what came of
/// it; and its updates, which helpers don't send yet. There is nothing to do
/// to a helper on its own: Stop stops the whole character.
struct HelperPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.requestedReply) private var requestedReply
    let session: AgentSession
    let helperID: String

    var body: some View {
        let _ = Self.printChangesIfAsked()
        if let helper = session.helpers.helper(helperID) {
            List {
                Section {
                    Text(helper.task)
                        .scaledFont(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    HelperSentBy(session: session)
                    HelperOutOrBack(helper: helper)
                        .scaledFont(.subheadline)
                    if let times = times(of: helper) {
                        Text(times)
                            .scaledFont(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if session.helpers.ids.count > 1 {
                        Text("\(session.helpers.ids.count) helpers in this conversation")
                            .scaledFont(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                if helper.isInConversation {
                    Section {
                        Button("Show in the Conversation", systemImage: "text.bubble") {
                            showInConversation(helper)
                        }
                    }
                }
                Section("Updates") {
                    Text("Helpers don't send updates while they work. \(session.name) tells you what they found.")
                        .scaledFont(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: helper.isOut) { wasOut, isOut in
                if wasOut, !isOut {
                    let announcement: String = "\(helper.task) is back"
                    AccessibilityNotification.Announcement(announcement).post()
                }
            }
        } else {
            NoHelpers()
        }
    }

    /// "Sent off at 14:02 · back at 14:09", each where it was seen, or `nil`
    /// with neither.
    private func times(of helper: HelperRoster.Helper) -> String? {
        var parts: [String] = []
        if let sent = helper.sentOffAt {
            parts.append("Sent off at \(sent.formatted(date: .omitted, time: .shortened))")
        }
        if !helper.isOut, let back = helper.cameBackAt {
            parts.append("\(parts.isEmpty ? "Back" : "back") at \(back.formatted(date: .omitted, time: .shortened))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Closes the helpers, and opens the character's conversation at the
    /// call that sent this one off, where what the character said next
    /// usually tells what came of it.
    private func showInConversation(_ helper: HelperRoster.Helper) {
        let entry = HelperRoster.entryID(of: helper.id, in: session.conversation)
        model.shownHelpers = nil
        model.select(session.id)
        if let entry {
            requestedReply.wrappedValue = RequestedReply(session: session.id, entry: entry)
        }
    }
}

/// "Sent by Builder", with the character's dot.
struct HelperSentBy: View {
    let session: AgentSession

    var body: some View {
        Label {
            Text("Sent by \(session.name)")
        } icon: {
            CharacterShirtDot(id: session.id)
        }
        .scaledFont(.subheadline)
    }
}

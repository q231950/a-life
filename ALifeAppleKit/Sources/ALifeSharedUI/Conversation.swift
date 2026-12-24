import ALifeClient
import SwiftUI

/// The conversation with one character: its status and the More menu, what
/// was said, the field for what to say next with files to hand over, and
/// Stop.
///
/// What only one interface adds, such as the lot's pictures of what the
/// Builder and the Conservationist can make, comes in through `accessory`,
/// which is drawn above the message field and is handed a way to start a
/// message with some words of its own. An interface that has the status,
/// the More menu and Stop in its toolbar leaves them out with
/// `showsControls`.
public struct ConversationView<Accessory: View>: View {
    @Environment(ServerConnection.self) private var server
    @Environment(\.narrator) private var narrator
    let session: AgentSession
    /// How tall the history may grow before it scrolls, or `nil` for as
    /// tall as there is room.
    let historyMaxHeight: CGFloat?
    /// Whether it shows the character's status and the More menu above
    /// the history, and Stop beside the message field.
    let showsControls: Bool
    /// Whether it has the message field, with the files to hand over. An
    /// interface leaves it out while it has its own way to talk, as Minimal
    /// does while you talk out loud.
    let showsMessageField: Bool
    /// What one interface adds above the message field.
    let accessory: (_ startMessage: @escaping (String) -> Void) -> Accessory
    @State private var draft = ""
    /// The pictures, videos and files to hand over with what you say next.
    @State private var attachments: [PendingAttachment] = []
    /// Whether the files are on their way, which takes a moment.
    @State private var isSending = false
    /// Whether the character's configuration is showing.
    @State private var showsConfiguration = false
    /// Whether the avatars to choose from are showing.
    @State private var showsAvatars = false
    @FocusState private var draftIsFocused: Bool

    /// The conversation with `session`, whose history grows up to
    /// `historyMaxHeight`, with `accessory` above the message field, and
    /// the status, the More menu and Stop unless `showsControls` is false.
    /// The accessory is handed `startMessage`, which puts words in the
    /// field, ready to be added to and sent. Without `showsMessageField`,
    /// there's no field and no files to hand over.
    public init(
        session: AgentSession,
        historyMaxHeight: CGFloat? = nil,
        showsControls: Bool = true,
        showsMessageField: Bool = true,
        @ViewBuilder accessory: @escaping (_ startMessage: @escaping (String) -> Void) -> Accessory
    ) {
        self.session = session
        self.historyMaxHeight = historyMaxHeight
        self.showsControls = showsControls
        self.showsMessageField = showsMessageField
        self.accessory = accessory
    }

    private var isConnected: Bool { server.phase == .live }

    private var prompt: String {
        session.isWaitingForYou ? "Answer \(session.name) first" : "Talk to \(session.name)"
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsControls {
                controls
            }

            // What was said, and what went wrong, each in a view of its own,
            // so something new in the conversation doesn't draw the message
            // field again.
            ConversationEntries(session: session, historyMaxHeight: historyMaxHeight)
            ConversationError(session: session)

            accessory { words in
                draft = words
                draftIsFocused = true
            }

            if showsMessageField {
                messageField
            }
        }
    }

    /// The field for what to say next, with the paperclip and Send, and
    /// the files picked to hand over above it.
    @ViewBuilder
    private var messageField: some View {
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
            if showsControls, session.status == .running || session.isWaitingForYou {
                Button("Stop", systemImage: "stop.fill") {
                    Task { await session.interrupt() }
                }
                .labelStyle(.iconOnly)
            }
        }
        .disabled(!isConnected)
    }

    /// The character's avatar, if it wears one, its status, and the More
    /// menu with the model, its configuration, the avatars to choose from
    /// and Start over.
    private var controls: some View {
        HStack(spacing: 6) {
            CharacterAvatar(session.avatar, size: 20)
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
                Button("Choose avatar", systemImage: "face.smiling") {
                    showsAvatars = true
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
        .sheet(isPresented: $showsConfiguration) {
            ConfigurationView(session: session)
        }
        .sheet(isPresented: $showsAvatars) {
            AvatarPickerView(session: session)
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

extension ConversationView where Accessory == EmptyView {
    /// The conversation with `session`, with nothing added, whose history
    /// grows up to `historyMaxHeight`, or as tall as there is room, with
    /// the status, the More menu and Stop unless `showsControls` is false.
    public init(session: AgentSession, historyMaxHeight: CGFloat? = nil, showsControls: Bool = true, showsMessageField: Bool = true) {
        self.init(
            session: session, historyMaxHeight: historyMaxHeight, showsControls: showsControls,
            showsMessageField: showsMessageField
        ) { _ in EmptyView() }
    }
}

/// A character's name and what it is up to, with a dot in the colour of its
/// status.
public struct CharacterStatus: View {
    let session: AgentSession

    public init(session: AgentSession) {
        self.session = session
    }

    public var body: some View {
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

/// What was said so far, or a line saying nothing has been. It reads the
/// conversation itself, so the view around it isn't drawn again for each
/// new entry.
struct ConversationEntries: View {
    let session: AgentSession
    /// How tall the history may grow before it scrolls, or `nil` for as
    /// tall as there is room.
    let historyMaxHeight: CGFloat?

    var body: some View {
        if session.conversation.isEmpty {
            Text("Nothing said yet.")
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
                // With room to fill, in the middle of it, so the message
                // field stays at the bottom.
                .frame(maxWidth: historyMaxHeight == nil ? CGFloat.infinity : nil,
                       maxHeight: historyMaxHeight == nil ? CGFloat.infinity : nil)
        } else {
            ConversationHistory(session: session, maxHeight: historyMaxHeight)
        }
    }
}

/// What went wrong the last time you asked the character's server for
/// something, if anything did.
struct ConversationError: View {
    let session: AgentSession

    var body: some View {
        if let error = session.lastError {
            Text(error)
                .scaledFont(.footnote)
                .foregroundStyle(.red)
        }
    }
}

/// Everything in the conversation so far, oldest first, in a view that
/// scrolls. It follows along as new things arrive, unless you've scrolled up
/// to read, and then offers a way back down.
///
/// Each row is handed its entry as a value and compared with what it showed
/// before (`ConversationRow`), so a new entry at the bottom draws one new
/// row, and an answered request only its own, not every message before it.
struct ConversationHistory: View {
    @Environment(ServerConnection.self) private var server
    let session: AgentSession
    /// How tall the conversation may grow before it scrolls, or `nil` for
    /// as tall as there is room.
    let maxHeight: CGFloat?

    private let bottomID = "bottom"

    @State private var contentHeight: CGFloat = 0
    @State private var isAtBottom = true
    /// The tool call or request being seen in full, once it's tapped.
    @State private var shownStep: ShownStep?
    /// The reply a tapped notification asked to show, if any.
    @Environment(\.requestedReply) private var requestedReply

    var body: some View {
        let _ = Self.printChangesIfAsked()
        let canAnswer = server.phase == .live
        let actions = rowActions
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(session.conversation) { entry in
                        ConversationRow(entry: entry, name: session.name, canAnswer: canAnswer, actions: actions)
                            .equatable()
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
                // A tapped notification's reply, once it has come, rather
                // than the latest.
                if showRequestedReply(with: proxy) { return }
                guard isAtBottom else { return }
                withAnimation { proxy.scrollTo(bottomID, anchor: .bottom) }
            }
            .onChange(of: requestedReply.wrappedValue, initial: true) {
                // A tapped notification's reply already in the conversation.
                _ = showRequestedReply(with: proxy)
            }
            .task(id: requestedReply.wrappedValue) {
                // A reply that never comes, as after starting over, leaves
                // the conversation at the latest.
                guard let reply = requestedReply.wrappedValue else { return }
                try? await Task.sleep(for: .seconds(10))
                if !Task.isCancelled, requestedReply.wrappedValue == reply { requestedReply.wrappedValue = nil }
            }
            // Only as tall as what's in it, up to the limit, if there is one.
            .frame(height: maxHeight.map { min(max(contentHeight, 20), $0) })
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

    /// What the rows can do: show a step in full, answer a request, and
    /// fetch a file handed over.
    private var rowActions: ConversationRow.Actions {
        let session = session
        let shownStep = $shownStep
        return ConversationRow.Actions(
            showDetails: { id in shownStep.wrappedValue = ShownStep(id: id) },
            answer: { approval, allow in
                Task { await session.respond(to: approval, allow: allow) }
            },
            contents: { upload in try await session.contents(of: upload) }
        )
    }

    /// Scrolls to what the conversation was asked to show, a tapped
    /// notification's reply, say, or a request waiting for you, from its
    /// start, if it is in this conversation by now, and then lets it go.
    /// Whether it was.
    private func showRequestedReply(with proxy: ScrollViewProxy) -> Bool {
        guard let reply = requestedReply.wrappedValue, reply.session == session.id else { return false }
        let row = reply.entry
        guard session.conversation.contains(where: { $0.id == row }) else { return false }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300)) // let the rows settle
            withAnimation { proxy.scrollTo(row, anchor: .top) }
            requestedReply.wrappedValue = nil
        }
        return true
    }
}

/// One entry in the conversation, drawn by its kind: a message, a tool
/// call, a request for a yes or no, or a file handed over.
///
/// It is handed its entry as a value, with the character's name and what
/// it can do, rather than the character's session to read from, and is
/// `Equatable` on what it shows, so it is drawn again only when its own
/// entry changes, not for everything else the character does.
struct ConversationRow: View, Equatable {
    /// What a row can do, which doesn't change what it shows.
    struct Actions {
        /// Shows the entry with this id in full.
        let showDetails: @MainActor (String) -> Void
        /// Answers a request, yes (`true`) or no.
        let answer: @MainActor (Approval, Bool) -> Void
        /// Fetches a file handed over, from the server.
        let contents: @MainActor (Upload) async throws -> Data
    }

    let entry: ConversationEntry
    /// The character's name, which its requests are asked in.
    let name: String
    /// Whether a request can be answered now, which it can't while the
    /// server is out of reach.
    let canAnswer: Bool
    let actions: Actions

    var body: some View {
        let _ = Self.printChangesIfAsked()
        switch entry {
        case .message(let message):
            MessageRow(message: message)
        case .toolUse(let toolUse):
            ToolUseRow(toolUse: toolUse, showDetails: showDetails)
        case .approval(let approval, let outcome):
            ApprovalRow(name: name, approval: approval, outcome: outcome, canAnswer: canAnswer,
                        answer: { allow in actions.answer(approval, allow) },
                        showDetails: showDetails)
        case .upload(let upload):
            UploadRow(upload: upload, contents: actions.contents, showDetails: showDetails)
        }
    }

    /// Shows this entry in full.
    private var showDetails: () -> Void {
        let id = entry.id
        let actions = actions
        return { actions.showDetails(id) }
    }

    /// The same when it shows the same, whatever its actions.
    nonisolated static func == (lhs: ConversationRow, rhs: ConversationRow) -> Bool {
        lhs.entry == rhs.entry && lhs.name == rhs.name && lhs.canAnswer == rhs.canAnswer
    }
}

/// Something said in the conversation, in full.
struct MessageRow: View {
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
struct ToolUseRow: View {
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
struct ApprovalRow: View {
    /// The character's name, which it asks in.
    let name: String
    let approval: Approval
    /// `nil` while it waits for an answer.
    let outcome: ApprovalOutcome?
    let canAnswer: Bool
    /// Answers it, yes (`true`) or no.
    let answer: (Bool) -> Void
    /// Shows the request in full.
    let showDetails: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(outcome == nil ? "\(name) wants to use \(approval.toolName)" : "\(name) asked to use \(approval.toolName)")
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
                ApprovalButtons(answer: answer)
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
struct ApprovalButtons: View {
    /// Answers the request, yes (`true`) or no.
    let answer: (Bool) -> Void

    var body: some View {
        HStack {
            Button("Allow") { answer(true) }
                .buttonStyle(.borderedProminent)
            Button("Deny") { answer(false) }
        }
    }
}

/// A step in the conversation picked to be seen in full, by its entry's id.
struct ShownStep: Identifiable {
    let id: String
}

extension AgentSession {
    /// The status's colour: orange while it waits for you, green while it
    /// works, and plain otherwise, paused by the usage limit too.
    public var statusColor: Color {
        if isWaitingForYou { return .orange }
        return status == .running ? .green : .secondary
    }
}

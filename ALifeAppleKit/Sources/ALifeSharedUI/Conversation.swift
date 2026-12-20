import ALifeClient
import SwiftUI

/// The conversation with one character: its status and the More menu, what
/// was said, the field for what to say next with files to hand over, and
/// Stop.
///
/// What only one interface adds, such as the lot's pictures of what the
/// Builder and the Conservationist can make, comes in through `accessory`,
/// which is drawn above the message field and is handed a way to start a
/// message with some words of its own.
public struct ConversationView<Accessory: View>: View {
    @Environment(ServerConnection.self) private var server
    @Environment(\.narrator) private var narrator
    let session: AgentSession
    /// How tall the history may grow before it scrolls, or `nil` for as
    /// tall as there is room.
    let historyMaxHeight: CGFloat?
    /// What one interface adds above the message field.
    let accessory: (_ startMessage: @escaping (String) -> Void) -> Accessory
    @State private var draft = ""
    /// The pictures, videos and files to hand over with what you say next.
    @State private var attachments: [PendingAttachment] = []
    /// Whether the files are on their way, which takes a moment.
    @State private var isSending = false
    @FocusState private var draftIsFocused: Bool

    /// The conversation with `session`, whose history grows up to
    /// `historyMaxHeight`, with `accessory` above the message field. The
    /// accessory is handed `startMessage`, which puts words in the field,
    /// ready to be added to and sent.
    public init(
        session: AgentSession,
        historyMaxHeight: CGFloat? = nil,
        @ViewBuilder accessory: @escaping (_ startMessage: @escaping (String) -> Void) -> Accessory
    ) {
        self.session = session
        self.historyMaxHeight = historyMaxHeight
        self.accessory = accessory
    }

    private var isConnected: Bool { server.phase == .live }

    private var prompt: String {
        session.isWaitingForYou ? "Answer \(session.name) first" : "Talk to \(session.name)"
    }

    public var body: some View {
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
                ConversationHistory(session: session, maxHeight: historyMaxHeight)
            }

            if let error = session.lastError {
                Text(error)
                    .scaledFont(.footnote)
                    .foregroundStyle(.red)
            }

            accessory { words in
                draft = words
                draftIsFocused = true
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
    /// grows up to `historyMaxHeight`, or as tall as there is room.
    public init(session: AgentSession, historyMaxHeight: CGFloat? = nil) {
        self.init(session: session, historyMaxHeight: historyMaxHeight) { _ in EmptyView() }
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

/// Everything in the conversation so far, oldest first, in a view that
/// scrolls. It follows along as new things arrive, unless you've scrolled up
/// to read, and then offers a way back down.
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

    /// The row of the reply a tapped notification asked to show, once it is
    /// in this conversation.
    private var requestedRow: String? {
        guard let reply = requestedReply.wrappedValue, reply.session == session.id else { return nil }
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
                    requestedReply.wrappedValue = nil
                }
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
struct ApprovalButtons: View {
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

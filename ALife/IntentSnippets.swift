import ALifeClient
import ALifeSharedUI
import AppIntents
import SwiftUI

/// The card Siri shows after sending a task: who was sent off, in its shirt
/// colour, and what for, in at most eight words, with a button to open its
/// conversation. It takes plain values rather than the task itself, so the
/// system can draw it again without looking the task up.
struct SentTaskSnippet: SnippetIntent {
    static let title: LocalizedStringResource = "Sent Task"

    @Parameter(title: "Agent ID")
    var agentID: String
    @Parameter(title: "Agent")
    var agentName: String
    @Parameter(title: "Colour")
    var agentColor: String?
    @Parameter(title: "Summary")
    var summary: String

    init() {}

    init(agentID: String, agentName: String, agentColor: String?, summary: String) {
        self.agentID = agentID
        self.agentName = agentName
        self.agentColor = agentColor
        self.summary = summary
    }

    func perform() async throws -> some IntentResult & ShowsSnippetView {
        .result(view: SentTaskCard(
            agent: AgentEntity(id: agentID, name: agentName, color: agentColor), summary: summary
        ))
    }
}

/// The view of `SentTaskSnippet`.
struct SentTaskCard: View {
    let agent: AgentEntity
    let summary: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "figure.walk")
                    .foregroundStyle(shirt)
                Text(agent.name)
                    .font(.headline)
                    .foregroundStyle(shirt)
            }
            Text(summary)
                .font(.body)
            HStack {
                Button(intent: OpenAgentIntent(target: agent)) {
                    Label("Open", systemImage: "arrow.up.forward.app")
                }
                // It asks first, since it stops whatever the character is doing.
                Button(intent: StopAgentIntent(agent: agent)) {
                    Label("Stop", systemImage: "stop.circle")
                }
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }

    private var shirt: Color { Color.shirt(agent.color) }
}

extension Color {
    /// A character's shirt colour, as `#RRGGBB`, or the accent colour if it
    /// has none.
    static func shirt(_ hex: String?) -> Color {
        guard let hex, let color = PlatformColor(hex: hex) else { return .accentColor }
        #if os(macOS)
        return Color(nsColor: color)
        #else
        return Color(uiColor: color)
        #endif
    }
}

/// The card Siri shows when you check on a task: the character, the task in a
/// few words, and how it is getting on, as it is each time the card is drawn,
/// with buttons to open the conversation and, while it goes on, to stop the
/// character. It carries the task's own fields, so it can look the progress
/// up again.
struct TaskStatusSnippet: SnippetIntent {
    static let title: LocalizedStringResource = "Task Status"

    @Parameter(title: "Agent ID")
    var sessionID: String
    @Parameter(title: "Conversation ID")
    var conversationID: String?
    @Parameter(title: "Message ID")
    var messageID: String?
    @Parameter(title: "Task")
    var task: String
    @Parameter(title: "Agent")
    var agentName: String
    @Parameter(title: "Colour")
    var agentColor: String?
    @Parameter(title: "Summary")
    var summary: String
    /// When it was sent, in seconds since 1970.
    @Parameter(title: "Sent")
    var sentAt: Double

    init() {}

    init(_ errand: Errand) {
        sessionID = errand.sessionID
        conversationID = errand.conversationID
        messageID = errand.messageID
        task = errand.task
        agentName = errand.agentName
        agentColor = errand.agentColor
        summary = errand.title
        sentAt = errand.sentAt.timeIntervalSince1970
    }

    private var errand: Errand {
        Errand(
            sessionID: sessionID, conversationID: conversationID, messageID: messageID, task: task, agentName: agentName,
            agentColor: agentColor, sentAt: Date(timeIntervalSince1970: sentAt), summary: summary
        )
    }

    func perform() async throws -> some IntentResult & ShowsSnippetView {
        let progress = try? await IntentServices.progress(of: errand).progress
        let text = progress?.sentence(agent: agentName, task: summary, time: IntentServices.time)
            ?? "Couldn't reach your a*life server to see how it is going."
        return .result(view: TaskStatusCard(
            agent: AgentEntity(id: sessionID, name: agentName, color: agentColor), summary: summary, text: text,
            isOver: progress?.isOver ?? true
        ))
    }
}

/// The view of `TaskStatusSnippet`.
struct TaskStatusCard: View {
    let agent: AgentEntity
    let summary: String
    let text: String
    let isOver: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "figure.walk")
                Text(agent.name).font(.headline)
            }
            .foregroundStyle(Color.shirt(agent.color))
            Text(summary).font(.body)
            Text(text).font(.footnote).foregroundStyle(.secondary)
            HStack {
                Button(intent: OpenAgentIntent(target: agent)) {
                    Label("Open", systemImage: "arrow.up.forward.app")
                }
                if !isOver {
                    Button(intent: StopAgentIntent(agent: agent)) {
                        Label("Stop", systemImage: "stop.circle")
                    }
                }
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }
}

/// The card Siri shows for who is on the lot: each character in its shirt
/// colour with what it is for, or what it is doing, and buttons to open its
/// conversation and, while it works, to stop it. It asks the server each
/// time it is drawn.
struct LotSnippet: SnippetIntent {
    static let title: LocalizedStringResource = "The Lot"

    func perform() async throws -> some IntentResult & ShowsSnippetView {
        let listing = await IntentServices.roster()
        return .result(view: LotCard(agents: listing.agents.map { AgentEntity($0, asOf: listing.asOf) }, asOf: listing.asOf))
    }
}

/// The view of `LotSnippet`.
struct LotCard: View {
    let agents: [AgentEntity]
    let asOf: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(agents, id: \.id) { agent in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: "figure.walk")
                        Text(agent.name).font(.headline)
                        Spacer()
                        Text(agent.status).font(.footnote).foregroundStyle(.secondary)
                    }
                    .foregroundStyle(Color.shirt(agent.color))
                    if let about = agent.about {
                        Text(about).font(.footnote).foregroundStyle(.secondary)
                    }
                    HStack {
                        Button(intent: OpenAgentIntent(target: agent)) {
                            Label("Open", systemImage: "arrow.up.forward.app")
                        }
                        if agent.status != "Free" {
                            Button(intent: StopAgentIntent(agent: agent)) {
                                Label("Stop", systemImage: "stop.circle")
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            if let asOf {
                Text("As of \(IntentServices.time(asOf)), when your server was last reached.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }
}

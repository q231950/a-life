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
            // Stopping the character is an intent of its own, which comes
            // with following a task up.
            Button(intent: OpenAgentIntent(target: agent)) {
                Label("Open", systemImage: "arrow.up.forward.app")
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }

    /// The character's shirt colour, or the accent colour if it has none.
    private var shirt: Color {
        guard let hex = agent.color, let color = PlatformColor(hex: hex) else { return .accentColor }
        #if os(macOS)
        return Color(nsColor: color)
        #else
        return Color(uiColor: color)
        #endif
    }
}

import ALifeClient
import SwiftUI

/// The model the character runs on, to change it, as a submenu of the more
/// menu: Claude Code's simple names, strongest first, each with the version
/// it stands for and what it's good for, and the agents file's to go back
/// to. A change applies at once if the character is working, or else when it
/// next starts, and every front end sees it.
public struct ModelMenu: View {
    let session: AgentSession
    let options: [ModelOption]

    /// The models in `options` for `session`, as the server offers them.
    public init(session: AgentSession, options: [ModelOption]) {
        self.session = session
        self.options = options
    }

    public var body: some View {
        Menu {
            ForEach(options) { option in
                Button {
                    Task { await session.setModel(option.model) }
                } label: {
                    if session.model == option.model {
                        Label(option.displayName, systemImage: "checkmark")
                    } else {
                        Text(option.displayName)
                    }
                    if let description = option.description {
                        Text(description)
                    }
                }
            }
            if session.model != session.fileModel {
                Divider()
                Button("As in the agents file (\(name(of: session.fileModel)))") {
                    Task { await session.setModel(nil) }
                }
            }
        } label: {
            Label("Model: \(session.model == nil ? "Default" : name(of: session.model))", systemImage: "cpu")
        }
    }

    private func name(of model: ClaudeModel?) -> String {
        guard let model else { return "Claude Code's default" }
        return options.first { $0.model == model }?.displayName ?? model.name
    }
}

/// Auto approve for the character you're talking to: while it's on, its
/// tool calls go ahead without asking you, and show in the conversation as
/// auto approved. Each character has its own, kept on the server.
public struct AutoApproveToggle: View {
    @Environment(ServerConnection.self) private var server
    let session: AgentSession

    public init(session: AgentSession) {
        self.session = session
    }

    public var body: some View {
        Toggle("Auto approve", systemImage: session.autoApprove ? "checkmark.shield.fill" : "checkmark.shield",
               isOn: session.autoApproveIsOn)
            .toggleStyle(.button)
            .buttonStyle(.bordered)
            .tint(session.autoApprove ? .mint : .gray)
            .scaledFont(.footnote)
            .lineLimit(1)
            .fixedSize()
            .disabled(server.phase != .live)
            .accessibilityHint("Lets \(session.name) use its tools without asking you")
    }
}

extension AgentSession {
    /// Auto approve as a switch, for a toggle: on while the character has
    /// it, and turning it changes it for every front end.
    public var autoApproveIsOn: Binding<Bool> {
        Binding(
            get: { self.autoApprove },
            set: { enabled in Task { await self.setAutoApprove(enabled) } }
        )
    }
}

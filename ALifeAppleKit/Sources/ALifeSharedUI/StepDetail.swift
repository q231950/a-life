import ALifeClient
import SwiftUI

/// A step the character took, in full: a tool it used, a request for a yes
/// or no and what became of it, which can be answered here too while it
/// waits, or a file handed over, by you or by the character. It follows the
/// conversation, so an answer given elsewhere shows.
struct StepDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let session: AgentSession
    /// The step's entry in the conversation.
    let entryID: String
    let canAnswer: Bool

    private var entry: ConversationEntry? {
        session.conversation.first { $0.id == entryID }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if case .toolUse(let toolUse)? = entry {
                        StepInput(title: "\(session.name) used \(toolUse.toolName)", input: toolUse.input)
                    } else if case .approval(let approval, let outcome)? = entry {
                        StepInput(
                            title: outcome == nil ? "\(session.name) wants to use \(approval.toolName)" : "\(session.name) asked to use \(approval.toolName)",
                            input: approval.input
                        )
                        if let outcome {
                            Label(outcome.label, systemImage: outcome.systemImage)
                                .scaledFont(.footnote, weight: .bold)
                                .foregroundStyle(outcome.color)
                        } else {
                            ApprovalButtons { allow in
                                Task { await session.respond(to: approval, allow: allow) }
                                dismiss()
                            }
                            .disabled(!canAnswer)
                        }
                    } else if case .upload(let upload)? = entry {
                        UploadDetail(session: session, upload: upload)
                    } else {
                        // Messages are shown in full already; this is one
                        // that went when the character started over.
                        Text("This is no longer in the conversation.")
                            .scaledFont(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(session.name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 320)
        #endif
    }
}

/// What a step was, and its input in full, with a button to copy it as
/// written, Markdown's marks and all. Also shows a text file handed over,
/// without a title.
struct StepInput: View {
    let title: String
    let input: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty {
                Text(title)
                    .scaledFont(.headline)
            }
            if input.isEmpty {
                Text("Nothing more to show.")
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text(ShownText.from(input))
                    .scaledFont(.callout, design: .monospaced)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                Button("Copy", systemImage: "doc.on.doc") { copy(input) }
                    .scaledFont(.footnote)
                    .buttonStyle(.bordered)
            }
        }
    }

    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

extension ApprovalOutcome {
    /// What became of the request, in a word or two.
    var label: String {
        switch self {
        case .allowed: return "Allowed"
        case .denied: return "Denied"
        case .autoApproved: return "Auto approved"
        case .withdrawn: return "No longer needed"
        case .unknown: return "Answered"
        }
    }

    /// A symbol for what became of the request.
    var systemImage: String {
        switch self {
        case .allowed: return "checkmark.circle.fill"
        case .denied: return "xmark.circle.fill"
        case .autoApproved: return "checkmark.shield.fill"
        case .withdrawn: return "minus.circle"
        case .unknown: return "circle"
        }
    }

    /// The colour it is shown in.
    var color: Color {
        switch self {
        case .allowed: return .green
        case .denied: return .red
        case .autoApproved: return .mint
        default: return .secondary
        }
    }
}

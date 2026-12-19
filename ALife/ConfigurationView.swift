import ALifeAPI
import ALifeClient
import SwiftUI

/// How a character is set up, as the server runs it, in plain text to read,
/// select and copy: who it is told it is, its permission mode, model,
/// workspace and tools, and the helper it sends off. Fetched when it opens.
struct ConfigurationView: View {
    @Environment(\.dismiss) private var dismiss
    let session: AgentSession
    @State private var configuration: AgentConfiguration?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    if let configuration {
                        Text(configuration.text)
                            .font(.system(.footnote, design: .monospaced))
                            .textSelection(.enabled)
                    } else if let problem {
                        Text(problem)
                            .scaledFont(.footnote)
                            .foregroundStyle(.red)
                    } else {
                        ProgressView()
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("\(session.name)'s configuration")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task {
            do {
                configuration = try await session.configuration()
            } catch {
                problem = "Couldn't read the configuration: \(error.localizedDescription)"
            }
        }
        .presentationDetents([.large])
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 480)
        #endif
    }
}

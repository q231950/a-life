import ALifeClient
import ALifeFakes
import SwiftUI

// Waiting for you with the sample characters, and no server behind it.
// Only previews go in a *Previews.swift file: it is the one kind of file in
// the package that may import ALifeFakes (scripts/check-module-boundaries.sh).

/// A second character waiting for you, with three requests.
private let askingThreeThings = SampleCharacters.state(id: "engineer-ii", name: "Engineer II", color: "#2E8B8B", [
    .conversationStarted(conversationID: "engineer-ii-1"),
    .message(Message(id: "engineer-ii-m1", kind: .user, speaker: "You", text: "Tidy up the world, please.")),
    .statusChanged(.running, stopReason: nil),
    .approvalRequested(Approval(id: "engineer-ii-p1", toolName: "Bash", input: "swift test --package-path ALifeKit")),
    .approvalRequested(Approval(id: "engineer-ii-p2", toolName: "Edit", input: "ALife/World.swift")),
    .approvalRequested(Approval(id: "engineer-ii-p3", toolName: "Bash", input: "git status")),
    .statusChanged(.idle, stopReason: .requiresAction),
])

/// Waiting for you's list on `server`, as a sheet shows it, or as a popover
/// does with `inSheet` false.
@MainActor
private func waitingForYou(_ server: ServerConnection, inSheet: Bool = true) -> some View {
    WaitingForYouList(inSheet: inSheet)
        .environment(server)
        .environment(AppModel(server: server, speechEngine: RecordingSpeechEngine()))
}

#Preview("Waiting for you") {
    waitingForYou(FakeServer.connection(with: SampleCharacters.all + [askingThreeThings]))
}

#Preview("Waiting for you, one") {
    waitingForYou(FakeServer.connection())
}

#Preview("Waiting for you, as a popover") {
    waitingForYou(FakeServer.connection(with: SampleCharacters.all + [askingThreeThings]), inSheet: false)
}

#Preview("Nobody's waiting for you") {
    // Paused by the usage limit isn't waiting for you.
    waitingForYou(FakeServer.connection(with: [SampleCharacters.running, SampleCharacters.pausedByUsageLimit]))
}

#Preview("Waiting for you, dark, large text") {
    waitingForYou(FakeServer.connection(with: SampleCharacters.all + [askingThreeThings]))
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.xxxLarge)
}

/// The button, with and without anyone to count, as a toolbar has it.
@MainActor
private func button(_ server: ServerConnection) -> some View {
    NavigationStack {
        Text("A conversation")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    WaitingForYouButton()
                }
            }
    }
    .environment(server)
    .environment(AppModel(server: server, speechEngine: RecordingSpeechEngine()))
}

#Preview("The button, two waiting") {
    button(FakeServer.connection(with: SampleCharacters.all + [askingThreeThings]))
}

#Preview("The button, nobody waiting") {
    button(FakeServer.connection(with: [SampleCharacters.idle]))
}

#Preview("A row") {
    let server = FakeServer.connection(with: SampleCharacters.all + [askingThreeThings])
    List {
        WaitingForYouRow(id: askingThreeThings.id)
        WaitingForYouRow(id: SampleCharacters.waitingForYou.id)
    }
    .environment(server)
}

import ALifeClient
import ALifeFakes
import SwiftUI

// A character's helpers with the sample characters, and no server behind
// them. Only previews go in a *Previews.swift file: it is the one kind of
// file in the package that may import ALifeFakes
// (scripts/check-module-boundaries.sh).

/// A character with one helper out, which opens straight to it.
private let withOneHelper = SampleCharacters.state(id: "surveyor", name: "Surveyor", color: "#C97B2A", [
    .conversationStarted(conversationID: "surveyor-1"),
    .message(Message(id: "surveyor-m1", kind: .user, speaker: "You", text: "How big is the lot?")),
    .statusChanged(.running, stopReason: nil),
    .toolUsed(ToolUse(id: "surveyor-h1", toolName: "Agent", input: "Measure the north corner")),
    .subagentStarted(Subagent(id: "surveyor-h1", task: "Measure the north corner")),
])

/// A character whose helpers are all back.
private let helpersBack = SampleCharacters.state(id: "planner", name: "Planner", color: "#7A6BD6", [
    .conversationStarted(conversationID: "planner-1"),
    .statusChanged(.running, stopReason: nil),
    .toolUsed(ToolUse(id: "planner-h1", toolName: "Agent", input: "Search the flower beds")),
    .subagentStarted(Subagent(id: "planner-h1", task: "Search the flower beds")),
    .subagentFinished(subagentID: "planner-h1"),
    .toolUsed(ToolUse(id: "planner-h2", toolName: "Agent", input: "Check the hedges")),
    .subagentStarted(Subagent(id: "planner-h2", task: "Check the hedges")),
    .subagentFinished(subagentID: "planner-h2"),
    .statusChanged(.idle, stopReason: .endTurn),
])

/// The sample characters, with two more helpers the front end saw go out
/// four minutes ago, one of them back a minute ago, so the times show.
@MainActor
private func withHelperTimes() -> ServerConnection {
    let server = FakeServer.connection(with: SampleCharacters.all + [withOneHelper, helpersBack])
    if let scout = server.session(SampleCharacters.withHelpers.id) {
        let fourMinutesAgo = Date().addingTimeInterval(-4 * 60)
        FakeServer.happen([
            .toolUsed(ToolUse(id: "scout-h4", toolName: "Agent", input: "Count the sheep in the far field")),
            .subagentStarted(Subagent(id: "scout-h4", task: "Count the sheep in the far field")),
        ], to: scout, at: fourMinutesAgo)
        FakeServer.happen([
            .toolUsed(ToolUse(id: "scout-h5", toolName: "Agent", input: "Look under the bridge")),
            .subagentStarted(Subagent(id: "scout-h5", task: "Look under the bridge")),
        ], to: scout, at: fourMinutesAgo)
        FakeServer.happen([.subagentFinished(subagentID: "scout-h5")], to: scout, at: Date().addingTimeInterval(-60))
    }
    return server
}

/// The helpers of the character with `id`, as a sheet shows them, or as a
/// popover does with `inSheet` false.
@MainActor
private func helpers(of id: String, inSheet: Bool = true) -> some View {
    let server = withHelperTimes()
    return HelpersView(sessionID: id, inSheet: inSheet)
        .environment(server)
        .environment(AppModel(server: server, speechEngine: RecordingSpeechEngine()))
}

#Preview("Several helpers") {
    helpers(of: SampleCharacters.withHelpers.id)
}

#Preview("Several helpers, as a popover") {
    helpers(of: SampleCharacters.withHelpers.id, inSheet: false)
}

#Preview("One helper, straight to it") {
    helpers(of: withOneHelper.id)
}

#Preview("All back") {
    helpers(of: helpersBack.id)
}

#Preview("No helpers in this conversation") {
    helpers(of: SampleCharacters.idle.id)
}

#Preview("Helpers, dark, large text") {
    helpers(of: SampleCharacters.withHelpers.id)
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.xxxLarge)
}

#Preview("A helper's page") {
    let server = withHelperTimes()
    let scout = server.session(SampleCharacters.withHelpers.id)!
    NavigationStack {
        HelperPage(session: scout, helperID: "scout-h4")
    }
    .environment(server)
    .environment(AppModel(server: server, speechEngine: RecordingSpeechEngine()))
}

#Preview("A helper's page, back") {
    let server = withHelperTimes()
    let scout = server.session(SampleCharacters.withHelpers.id)!
    NavigationStack {
        HelperPage(session: scout, helperID: "scout-h5")
    }
    .environment(server)
    .environment(AppModel(server: server, speechEngine: RecordingSpeechEngine()))
}

#Preview("The buttons") {
    let server = withHelperTimes()
    let scout = server.session(SampleCharacters.withHelpers.id)!
    let gardener = server.session(SampleCharacters.idle.id)!
    VStack(spacing: 16) {
        HelpersButton(session: scout, place: .list)
        HelpersButton(session: scout, place: .conversation)
        HelpersButton(session: gardener, place: .conversation)
    }
    .padding()
    .environment(server)
    .environment(AppModel(server: server, speechEngine: RecordingSpeechEngine()))
}

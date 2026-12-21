import XCTest
@testable import ALifeClient

/// What a character waiting for you is asking, in a line, as Waiting for
/// you lists it.
@MainActor
final class WaitingRequestTests: XCTestCase {
    private let started = SessionEvent.conversationStarted(conversationID: "c1")
    private let running = SessionEvent.statusChanged(.running, stopReason: nil)
    private let stoppedToAsk = SessionEvent.statusChanged(.idle, stopReason: .requiresAction)

    private func asking(_ id: String, _ tool: String, _ input: String) -> SessionEvent {
        .approvalRequested(Approval(id: id, toolName: tool, input: input))
    }

    func testARequestInALine() async {
        XCTAssertEqual(Approval(toolName: "Bash", input: "swift test --package-path ALifeKit").inALine,
                       "Run Bash: swift test --package-path ALifeKit")
        XCTAssertEqual(Approval(toolName: "Edit", input: "/Users/me/a-life/ALife/World.swift").inALine, "Edit World.swift")
        XCTAssertEqual(Approval(toolName: "Write", input: "buildings/barn.md").inALine, "Write barn.md")
        XCTAssertEqual(Approval(toolName: "WebFetch", input: "https://example.com").inALine, "Use WebFetch: https://example.com")
        XCTAssertEqual(Approval(toolName: "Agent", input: "").inALine, "Use Agent")
    }

    func testOnlyTheFirstLineOfItsInput() async {
        XCTAssertEqual(Approval(toolName: "Bash", input: "cd ALifeKit\nswift test").inALine, "Run Bash: cd ALifeKit")
        // A file tool's input that isn't a path is said as any other's.
        XCTAssertEqual(Approval(toolName: "Edit", input: "Change the colours of the barn").inALine,
                       "Use Edit: Change the colours of the barn")
    }

    func testTheOldestRequestAndHowManyMore() async {
        let builder = AgentSession.character(
            "builder", "Builder", started, running,
            asking("p1", "Bash", "swift test"), asking("p2", "Edit", "World.swift"), asking("p3", "Bash", "ls"),
            stoppedToAsk
        )
        XCTAssertEqual(builder.waitingRequestText, "Run Bash: swift test and 2 more")
        builder.happen(.approvalResolved(approvalID: "p1", outcome: .allowed))
        builder.happen(.approvalResolved(approvalID: "p3", outcome: .denied))
        XCTAssertEqual(builder.waitingRequestText, "Edit World.swift")
    }

    func testNothingWhileItIsntWaitingForYou() async {
        let builder = AgentSession.character("builder", "Builder", started, running)
        XCTAssertNil(builder.waitingRequestText)
        // With auto approve on, it goes ahead without asking.
        builder.happen(.autoApproveChanged(true))
        builder.happen(asking("p1", "Bash", "swift test"))
        XCTAssertNil(builder.waitingRequestText)
    }
}

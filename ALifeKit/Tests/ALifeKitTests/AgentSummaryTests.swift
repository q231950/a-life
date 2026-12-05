import ALifeAPI
import XCTest

/// What a character is for, and the brief list of who is on the lot.
final class AgentSummaryTests: XCTestCase {
    private func json(_ value: some Encodable) throws -> [String: Any] {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601 // whatever the encoder's dates
        return try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(value)) as? [String: Any])
    }

    func testASessionTravelsWithWhatItsCharacterIsForOrWithoutIt() throws {
        let state = SessionState(id: "builder", name: "Builder", color: "#F2A633", about: "Builds, changes and pulls down buildings")
        XCTAssertEqual(try json(state)["about"] as? String, "Builds, changes and pulls down buildings")
        XCTAssertEqual(try JSONDecoder().decode(SessionState.self, from: JSONEncoder().encode(state)), state)

        // Left out when there is none.
        let plain = SessionState(id: "builder", name: "Builder")
        XCTAssertNil(try json(plain)["about"])
        XCTAssertNil(try JSONDecoder().decode(SessionState.self, from: JSONEncoder().encode(plain)).about)

        // What servers from before it sent.
        let old = #"{"id":"builder","name":"Builder","status":"idle","messages":[],"approvals":[],"last_seq":0}"#
        XCTAssertNil(try JSONDecoder().decode(SessionState.self, from: Data(old.utf8)).about)
    }

    func testItStaysWhenAConversationStartsOver() {
        var state = SessionState(id: "builder", name: "Builder", about: "Builds")
        state.apply(EventEnvelope(seq: 1, event: .conversationStarted(conversationID: "c1")))
        state.apply(EventEnvelope(seq: 2, event: .conversationStarted(conversationID: "c2")))
        XCTAssertEqual(state.about, "Builds")
    }

    func testASummaryIsMadeOfASession() {
        var state = SessionState(id: "builder", name: "Builder", color: "#F2A633", about: "Builds")
        state.apply(EventEnvelope(seq: 1, event: .conversationStarted(conversationID: "c1")))
        state.apply(EventEnvelope(seq: 2, event: .statusChanged(.running, stopReason: nil)))
        state.apply(EventEnvelope(seq: 3, event: .activityChanged("Edit")))
        state.apply(EventEnvelope(seq: 4, event: .approvalRequested(Approval(id: "p1", toolName: "bash", input: "ls"))))
        state.apply(EventEnvelope(seq: 5, event: .subagentStarted(Subagent(id: "s1", task: "Dig"))))
        let summary = AgentSummary(state)
        XCTAssertEqual(summary, AgentSummary(
            id: "builder", name: "Builder", color: "#F2A633", about: "Builds", status: .running, stopReason: nil,
            resumesAt: nil, activity: "Edit", approvals: 1, subagents: 1, autoApprove: false, conversationID: "c1", lastSeq: 5
        ))
        XCTAssertTrue(summary.isWaitingForYou)

        // Waiting calls are allowed straight away with auto approve on.
        state.apply(EventEnvelope(seq: 6, event: .autoApproveChanged(true)))
        XCTAssertFalse(AgentSummary(state).isWaitingForYou)
    }

    func testASummaryRoundTripsWithItsDateInSecondsSince1970() throws {
        let summary = AgentSummary(
            id: "engineer", name: "a*life Engineer", color: "#8050C8", about: "Changes a*life", status: .idle, stopReason: .usageLimit,
            resumesAt: Date(timeIntervalSince1970: 1_800_000_000), activity: nil, approvals: 0, subagents: 2, autoApprove: true,
            conversationID: "c9", lastSeq: 40
        )
        let object = try json(summary)
        XCTAssertEqual(object["resumes_at"] as? Double, 1_800_000_000)
        XCTAssertEqual(object["stop_reason"] as? String, "usage_limit")
        XCTAssertEqual(object["auto_approve"] as? Bool, true)
        XCTAssertEqual(object["conversation_id"] as? String, "c9")
        XCTAssertEqual(object["last_seq"] as? Int, 40)
        XCTAssertEqual(try JSONDecoder().decode(AgentSummary.self, from: JSONEncoder().encode(summary)), summary)
    }

    func testASummaryLeavesOutWhatItHasNot() throws {
        let object = try json(AgentSummary(id: "builder", name: "Builder"))
        XCTAssertEqual(Set(object.keys), ["id", "name", "status", "approvals", "subagents", "auto_approve", "last_seq"])
    }

    func testASummaryReadsWhatIsMissingAndWhatIsUnknown() throws {
        let minimal = try JSONDecoder().decode(AgentSummary.self, from: Data(#"{"id":"builder","name":"Builder","status":"idle"}"#.utf8))
        XCTAssertEqual(minimal, AgentSummary(id: "builder", name: "Builder"))
        let future = try JSONDecoder().decode(AgentSummary.self, from: Data(#"{"id":"builder","name":"Builder","status":"napping","stop_reason":"boredom"}"#.utf8))
        XCTAssertEqual(future.status, .unknown)
        XCTAssertEqual(future.stopReason, .unknown)
    }
}

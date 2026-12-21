import ALifeAPI
import XCTest

final class SessionStateTests: XCTestCase {
    func testEventsSurviveARoundTripThroughJSON() throws {
        let events: [SessionEvent] = [
            .conversationStarted(conversationID: "c1"),
            .statusChanged(.idle, stopReason: .requiresAction),
            .statusChanged(.running, stopReason: nil),
            .activityChanged("bash"),
            .activityChanged(nil),
            .message(Message(id: "m1", kind: .agent, speaker: "Gardener", text: "Trimmed the bushes")),
            .approvalRequested(Approval(id: "p1", toolName: "bash", input: "ls")),
            .approvalResolved(approvalID: "p1"),
            .approvalResolved(approvalID: "p1", outcome: .denied),
            .toolUsed(ToolUse(id: "t1", toolName: "Read", input: "lot.md")),
            .subagentStarted(Subagent(id: "s1", task: "Search the flower beds")),
            .subagentFinished(subagentID: "s1"),
            .autoApproveChanged(true),
            .approvalResolved(approvalID: "p1", outcome: .autoApproved),
        ]
        for (index, event) in events.enumerated() {
            let envelope = EventEnvelope(seq: index + 1, event: event)
            let decoded = try JSONDecoder().decode(EventEnvelope.self, from: JSONEncoder().encode(envelope))
            XCTAssertEqual(decoded, envelope)
        }
    }

    func testAnEventSaysWhenItHappenedInSecondsSince1970() throws {
        let envelope = EventEnvelope(seq: 3, event: .activityChanged("read"), time: Date(timeIntervalSince1970: 1_800_000_000.5))
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(envelope)) as? [String: Any]
        XCTAssertEqual(json?["time"] as? Double, 1_800_000_000.5)
        XCTAssertEqual(try JSONDecoder().decode(EventEnvelope.self, from: JSONEncoder().encode(envelope)), envelope)

        // Servers from before events had a time don't send one.
        let old = #"{"seq":3,"event":{"type":"session.activity","activity":"read"}}"#
        XCTAssertNil(try JSONDecoder().decode(EventEnvelope.self, from: Data(old.utf8)).time)
    }

    func testWireFormatUsesSnakeCaseAndATypeField() throws {
        let approval = Approval(id: "p1", toolName: "bash", input: "ls")
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(EventEnvelope(seq: 7, event: .approvalRequested(approval)))) as? [String: Any]
        let event = json?["event"] as? [String: Any]
        XCTAssertEqual(json?["seq"] as? Int, 7)
        XCTAssertEqual(event?["type"] as? String, "approval.requested")
        XCTAssertEqual((event?["approval"] as? [String: Any])?["tool_name"] as? String, "bash")

        let started = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SessionEvent.subagentStarted(Subagent(id: "s1", task: "Count the snails")))) as? [String: Any]
        XCTAssertEqual(started?["type"] as? String, "subagent.started")
        XCTAssertEqual((started?["subagent"] as? [String: Any])?["task"] as? String, "Count the snails")
        let finished = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SessionEvent.subagentFinished(subagentID: "s1"))) as? [String: Any]
        XCTAssertEqual(finished?["type"] as? String, "subagent.finished")
        XCTAssertEqual(finished?["subagent_id"] as? String, "s1")

        var state = SessionState(id: "builder", name: "Builder", color: "#F2A633")
        state.apply(EventEnvelope(seq: 1, event: .conversationStarted(conversationID: "c1")))
        state.apply(EventEnvelope(seq: 2, event: .statusChanged(.idle, stopReason: .endTurn)))
        let snapshot = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any]
        XCTAssertEqual(snapshot?["id"] as? String, "builder")
        XCTAssertEqual(snapshot?["name"] as? String, "Builder")
        XCTAssertEqual(snapshot?["color"] as? String, "#F2A633")
        XCTAssertEqual(snapshot?["conversation_id"] as? String, "c1")
        XCTAssertEqual(snapshot?["stop_reason"] as? String, "end_turn")
        XCTAssertEqual(snapshot?["last_seq"] as? Int, 2)
    }

    func testWaitingForTheUsageLimitSaysWhenItCarriesOn() throws {
        // As the server sends it: seconds since 1970.
        let json = #"{"seq":4,"event":{"type":"session.status","status":"idle","stop_reason":"usage_limit","resumes_at":1800010860}}"#
        let envelope = try JSONDecoder().decode(EventEnvelope.self, from: Data(json.utf8))
        let resumesAt = Date(timeIntervalSince1970: 1_800_010_860)
        XCTAssertEqual(envelope.event, .statusChanged(.idle, stopReason: .usageLimit, resumesAt: resumesAt))
        XCTAssertEqual(try JSONDecoder().decode(EventEnvelope.self, from: JSONEncoder().encode(envelope)), envelope)

        var state = SessionState(id: "builder", name: "Builder")
        state.apply(EventEnvelope(seq: 1, event: .conversationStarted(conversationID: "c1")))
        state.apply(envelope)
        XCTAssertEqual(state.stopReason, .usageLimit)
        XCTAssertEqual(state.resumesAt, resumesAt)
        // In the snapshot too, in seconds since 1970, whatever the encoder's dates.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let snapshot = try JSONSerialization.jsonObject(with: encoder.encode(state)) as? [String: Any]
        XCTAssertEqual(snapshot?["stop_reason"] as? String, "usage_limit")
        XCTAssertEqual(snapshot?["resumes_at"] as? Double, 1_800_010_860)
        XCTAssertEqual(try JSONDecoder().decode(SessionState.self, from: encoder.encode(state)), state)

        // Carrying on, it no longer waits.
        state.apply(EventEnvelope(seq: 5, event: .statusChanged(.running, stopReason: nil)))
        XCTAssertNil(state.resumesAt)

        // Servers from before it don't say when, and older front ends don't
        // know the stop reason.
        let old = #"{"seq":4,"event":{"type":"session.status","status":"idle","stop_reason":"end_turn"}}"#
        XCTAssertEqual(try JSONDecoder().decode(EventEnvelope.self, from: Data(old.utf8)).event, .statusChanged(.idle, stopReason: .endTurn))
    }

    func testUnknownEventsAndValuesAreTolerated() throws {
        let json = #"[{"seq":1,"event":{"type":"weather.changed","sky":"rain"}},{"seq":2,"event":{"type":"session.status","status":"napping","stop_reason":"bored"}}]"#
        let envelopes = try JSONDecoder().decode([EventEnvelope].self, from: Data(json.utf8))
        XCTAssertEqual(envelopes.map(\.event), [.unknown(type: "weather.changed"), .statusChanged(.unknown, stopReason: .unknown)])
    }

    func testASnapshotFromBeforeThereWereHelpersStillDecodes() throws {
        let json = #"{"id":"gardener","name":"Gardener","status":"idle","messages":[],"approvals":[],"last_seq":3}"#
        let state = try JSONDecoder().decode(SessionState.self, from: Data(json.utf8))
        XCTAssertEqual(state.id, "gardener")
        XCTAssertEqual(state.lastSeq, 3)
        XCTAssertTrue(state.subagents.isEmpty)
        XCTAssertNil(state.color) // nor colours
    }

    func testTheColourOutlastsTheConversation() {
        var state = SessionState(id: "engineer", name: "Engineer", color: "#8050C8")
        state.apply(EventEnvelope(seq: 1, event: .conversationStarted(conversationID: "c1")))
        state.apply(EventEnvelope(seq: 2, event: .message(Message(kind: .user, speaker: "You", text: "Fix the build"))))
        state.apply(EventEnvelope(seq: 3, event: .conversationStarted(conversationID: "c2")))
        XCTAssertEqual(state.color, "#8050C8")
        XCTAssertEqual(state.name, "Engineer")
        XCTAssertTrue(state.messages.isEmpty)
    }

    func testHelpersComeAndGo() {
        var state = SessionState(id: "gardener", name: "Gardener")
        let beds = Subagent(id: "s1", task: "Search the flower beds")
        let snails = Subagent(id: "s2", task: "Count the snails")
        let events: [SessionEvent] = [
            .conversationStarted(conversationID: "c1"),
            .subagentStarted(beds),
            .subagentStarted(snails),
            .subagentStarted(beds), // a repeat changes nothing
        ]
        for (index, event) in events.enumerated() {
            state.apply(EventEnvelope(seq: index + 1, event: event))
        }
        XCTAssertEqual(state.subagents, [beds, snails])

        // One that has reported back is no longer listed.
        state.apply(EventEnvelope(seq: 5, event: .subagentFinished(subagentID: "s1")))
        XCTAssertEqual(state.subagents, [snails])

        // A new conversation has no helpers out.
        state.apply(EventEnvelope(seq: 6, event: .conversationStarted(conversationID: "c2")))
        XCTAssertTrue(state.subagents.isEmpty)
    }

    func testTheWholeConversationIsKeptInOrder() {
        var state = SessionState(id: "builder", name: "Builder")
        let hello = Message(id: "m1", kind: .user, speaker: "You", text: "Move the shed")
        let looking = Message(id: "m2", kind: .agent, speaker: "Builder", text: "Let me look first.")
        let read = ToolUse(id: "t1", toolName: "Read", input: "lot.md")
        let move = ToolUse(id: "t2", toolName: "Bash", input: "mv shed north")
        let askToMove = Approval(id: "p1", toolName: "Bash", input: "mv shed north", toolUseID: "t2")
        let askToPaint = Approval(id: "p2", toolName: "Write", input: "construction-worker: shed.md")
        let done = Message(id: "m3", kind: .agent, speaker: "Builder", text: "Moved it.")
        let events: [SessionEvent] = [
            .conversationStarted(conversationID: "c1"),
            .message(hello),
            .message(looking),
            .toolUsed(read),
            .toolUsed(read), // a repeat changes nothing
            .toolUsed(move),
            .approvalRequested(askToMove), // takes the place of the tool use it asks about
            .approvalRequested(askToMove),
            .approvalResolved(approvalID: "p1", outcome: .allowed),
            .approvalRequested(askToPaint),
        ]
        for (index, event) in events.enumerated() {
            state.apply(EventEnvelope(seq: index + 1, event: event))
        }
        XCTAssertEqual(state.messages, [hello, looking])
        XCTAssertEqual(state.approvals, [askToPaint]) // only the one waiting
        XCTAssertEqual(state.conversation, [
            .message(hello),
            .message(looking),
            .toolUse(read),
            .approval(askToMove, outcome: .allowed),
            .approval(askToPaint, outcome: nil),
        ])

        // Withdrawn by a stop, and an older server that doesn't say how.
        state.apply(EventEnvelope(seq: 11, event: .approvalResolved(approvalID: "p2", outcome: .withdrawn)))
        state.apply(EventEnvelope(seq: 12, event: .approvalRequested(Approval(id: "p3", toolName: "Bash", input: "ls"))))
        state.apply(EventEnvelope(seq: 13, event: .approvalResolved(approvalID: "p3")))
        state.apply(EventEnvelope(seq: 14, event: .message(done)))
        XCTAssertTrue(state.approvals.isEmpty)
        XCTAssertEqual(state.conversation.suffix(3), [
            .approval(askToPaint, outcome: .withdrawn),
            .approval(Approval(id: "p3", toolName: "Bash", input: "ls"), outcome: .unknown),
            .message(done),
        ])

        // It survives a snapshot, and a new conversation empties it.
        let decoded = try? JSONDecoder().decode(SessionState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded, state)
        state.apply(EventEnvelope(seq: 15, event: .conversationStarted(conversationID: "c2")))
        XCTAssertTrue(state.conversation.isEmpty)
    }

    func testOlderAndNewerWireFormatsOfTheConversationAreTolerated() throws {
        // An approval.resolved from before it said how.
        let resolved = try JSONDecoder().decode(SessionEvent.self, from: Data(#"{"type":"approval.resolved","approval_id":"p1"}"#.utf8))
        XCTAssertEqual(resolved, .approvalResolved(approvalID: "p1", outcome: nil))
        let outcome = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SessionEvent.approvalResolved(approvalID: "p1", outcome: .allowed))) as? [String: Any]
        XCTAssertEqual(outcome?["outcome"] as? String, "allowed")
        let used = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SessionEvent.toolUsed(ToolUse(id: "t1", toolName: "Read", input: "lot.md")))) as? [String: Any]
        XCTAssertEqual(used?["type"] as? String, "tool.used")
        XCTAssertEqual((used?["tool_use"] as? [String: Any])?["tool_name"] as? String, "Read")

        // A snapshot from before the conversation was kept makes one of the
        // messages and the approvals waiting.
        let old = #"{"id":"builder","name":"Builder","status":"idle","messages":[{"id":"m1","kind":"user","speaker":"You","text":"Hi"}],"approvals":[{"id":"p1","tool_name":"bash","input":"ls"}],"last_seq":3}"#
        let state = try JSONDecoder().decode(SessionState.self, from: Data(old.utf8))
        XCTAssertEqual(state.conversation, [
            .message(Message(id: "m1", kind: .user, speaker: "You", text: "Hi")),
            .approval(Approval(id: "p1", toolName: "bash", input: "ls"), outcome: nil),
        ])

        // Entries and outcomes from a newer server are skipped or tolerated.
        let newer = #"{"id":"builder","name":"Builder","status":"idle","messages":[],"approvals":[],"conversation":[{"type":"weather","sky":"rain"},{"type":"approval","approval":{"id":"p1","tool_name":"bash","input":"ls"},"outcome":"shrugged"}],"last_seq":3}"#
        let later = try JSONDecoder().decode(SessionState.self, from: Data(newer.utf8))
        XCTAssertEqual(later.conversation, [.approval(Approval(id: "p1", toolName: "bash", input: "ls"), outcome: .unknown)])
    }

    func testAutoApproveIsTheSessionsOwnAndTravelsAsSnakeCase() throws {
        let event = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SessionEvent.autoApproveChanged(true))) as? [String: Any]
        XCTAssertEqual(event?["type"] as? String, "session.auto_approve")
        XCTAssertEqual(event?["auto_approve"] as? Bool, true)
        let resolved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SessionEvent.approvalResolved(approvalID: "p1", outcome: .autoApproved))) as? [String: Any]
        XCTAssertEqual(resolved?["outcome"] as? String, "auto_approved")

        // Off until it's turned on, in each session on its own.
        var builder = SessionState(id: "builder", name: "Builder")
        let gardener = SessionState(id: "gardener", name: "Gardener")
        XCTAssertFalse(builder.autoApprove)
        let approval = Approval(id: "p1", toolName: "Bash", input: "ls")
        let events: [SessionEvent] = [
            .conversationStarted(conversationID: "c1"),
            .autoApproveChanged(true),
            .approvalRequested(approval),
            .approvalResolved(approvalID: "p1", outcome: .autoApproved),
        ]
        for (index, event) in events.enumerated() {
            builder.apply(EventEnvelope(seq: index + 1, event: event))
        }
        XCTAssertTrue(builder.autoApprove)
        XCTAssertFalse(gardener.autoApprove)
        // The request stays in the conversation, settled as auto approved.
        XCTAssertTrue(builder.approvals.isEmpty)
        XCTAssertEqual(builder.conversation, [.approval(approval, outcome: .autoApproved)])

        // It survives a snapshot, and an older one without it is off.
        let snapshot = try JSONSerialization.jsonObject(with: JSONEncoder().encode(builder)) as? [String: Any]
        XCTAssertEqual(snapshot?["auto_approve"] as? Bool, true)
        XCTAssertEqual(try JSONDecoder().decode(SessionState.self, from: JSONEncoder().encode(builder)), builder)
        let old = #"{"id":"builder","name":"Builder","status":"idle","messages":[],"approvals":[],"last_seq":3}"#
        XCTAssertFalse(try JSONDecoder().decode(SessionState.self, from: Data(old.utf8)).autoApprove)

        // A new conversation starts with it off; the server says again if it isn't.
        builder.apply(EventEnvelope(seq: 5, event: .conversationStarted(conversationID: "c2")))
        XCTAssertFalse(builder.autoApprove)
        builder.apply(EventEnvelope(seq: 6, event: .autoApproveChanged(false)))
        XCTAssertFalse(builder.autoApprove)
    }

    func testTheModelIsTheCharactersAndTravelsAsSnakeCase() throws {
        let event = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SessionEvent.modelChanged(.opus, fileModel: .haiku))) as? [String: Any]
        XCTAssertEqual(event?["type"] as? String, "session.model")
        XCTAssertEqual(event?["model"] as? String, "opus")
        XCTAssertEqual(event?["file_model"] as? String, "haiku")
        for model in [ClaudeModel.haiku, nil] {
            let data = try JSONEncoder().encode(EventEnvelope(seq: 1, event: .modelChanged(model, fileModel: nil)))
            XCTAssertEqual(try JSONDecoder().decode(EventEnvelope.self, from: data).event, .modelChanged(model, fileModel: nil))
        }
        // A model this version doesn't know is as good as none.
        let newer = #"{"seq":1,"event":{"type":"session.model","model":"mythos","file_model":"haiku"}}"#
        XCTAssertEqual(try JSONDecoder().decode(EventEnvelope.self, from: Data(newer.utf8)).event, .modelChanged(nil, fileModel: .haiku))

        var builder = SessionState(id: "builder", name: "Builder")
        builder.apply(EventEnvelope(seq: 1, event: .modelChanged(.opus, fileModel: .haiku)))
        XCTAssertEqual(builder.model, .opus)
        // Starting over keeps it, and the agents file's.
        builder.apply(EventEnvelope(seq: 2, event: .conversationStarted(conversationID: "c2")))
        XCTAssertEqual(builder.model, .opus)
        XCTAssertEqual(builder.fileModel, .haiku)

        let snapshot = try JSONSerialization.jsonObject(with: JSONEncoder().encode(builder)) as? [String: Any]
        XCTAssertEqual(snapshot?["model"] as? String, "opus")
        XCTAssertEqual(snapshot?["file_model"] as? String, "haiku")
        XCTAssertEqual(try JSONDecoder().decode(SessionState.self, from: JSONEncoder().encode(builder)), builder)

        // Servers from before characters had models, or with one this
        // version doesn't know.
        let old = #"{"id":"b","name":"B","status":"idle","messages":[],"approvals":[],"last_seq":0}"#
        XCTAssertNil(try JSONDecoder().decode(SessionState.self, from: Data(old.utf8)).model)
        let unknown = #"{"id":"b","name":"B","status":"idle","messages":[],"approvals":[],"last_seq":0,"model":"mythos","file_model":"haiku"}"#
        let decoded = try JSONDecoder().decode(SessionState.self, from: Data(unknown.utf8))
        XCTAssertNil(decoded.model)
        XCTAssertEqual(decoded.fileModel, .haiku)
    }

    func testAModelChoiceIsOneOfTheSimpleNames() throws {
        XCTAssertEqual(ClaudeModel.allCases.map(\.rawValue), ["fable", "opus", "sonnet", "haiku"])
        XCTAssertEqual(ClaudeModel.names, "fable, opus, sonnet or haiku")
        XCTAssertEqual(ClaudeModel.opus.name, "Opus")
        XCTAssertEqual(String(decoding: try JSONEncoder().encode(ModelChoiceRequest(model: nil)), as: UTF8.self), #"{"model":null}"#)
        XCTAssertNil(try JSONDecoder().decode(ModelChoiceRequest.self, from: Data(#"{}"#.utf8)).model)
        XCTAssertEqual(try JSONDecoder().decode(ModelChoiceRequest.self, from: Data(#"{"model":"sonnet"}"#.utf8)).model, .sonnet)
        XCTAssertThrowsError(try JSONDecoder().decode(ModelChoiceRequest.self, from: Data(#"{"model":"opus-5"}"#.utf8))) { error in
            // Read from the error itself: Linux escapes the apostrophe when it prints one.
            guard case DecodingError.dataCorrupted(let context)? = error as? DecodingError else { return XCTFail("\(error)") }
            XCTAssertEqual(context.debugDescription, "\"opus-5\" isn't one of the models a character can run on: fable, opus, sonnet or haiku.")
        }
    }

    func testApplyingEventsBuildsTheState() {
        var state = SessionState(id: "builder", name: "Builder")
        let approval = Approval(id: "p1", toolName: "bash", input: "ls")
        let events: [SessionEvent] = [
            .conversationStarted(conversationID: "c1"),
            .message(Message(id: "m1", kind: .user, speaker: "You", text: "Move the shed")),
            .message(Message(id: "m1", kind: .user, speaker: "You", text: "Move the shed")), // a repeat changes nothing
            .statusChanged(.running, stopReason: nil),
            .activityChanged("read"),
            .activityChanged(nil),
            .approvalRequested(approval),
            .statusChanged(.idle, stopReason: .requiresAction),
        ]
        for (index, event) in events.enumerated() {
            state.apply(EventEnvelope(seq: index + 1, event: event))
        }
        XCTAssertEqual(state.conversationID, "c1")
        XCTAssertEqual(state.status, .idle)
        XCTAssertEqual(state.stopReason, .requiresAction)
        XCTAssertNil(state.activity)
        XCTAssertEqual(state.messages.count, 1)
        XCTAssertEqual(state.approvals, [approval])
        XCTAssertEqual(state.lastSeq, 8)

        state.apply(EventEnvelope(seq: 9, event: .approvalResolved(approvalID: "p1")))
        state.apply(EventEnvelope(seq: 10, event: .activityChanged("bash")))
        XCTAssertTrue(state.approvals.isEmpty)
        XCTAssertEqual(state.activity, "bash")

        // A new conversation wipes what was known about the old one, but the
        // session is still the same character's.
        state.apply(EventEnvelope(seq: 11, event: .conversationStarted(conversationID: "c2")))
        XCTAssertEqual(state.id, "builder")
        XCTAssertEqual(state.name, "Builder")
        XCTAssertEqual(state.conversationID, "c2")
        XCTAssertEqual(state.status, .idle)
        XCTAssertNil(state.activity)
        XCTAssertTrue(state.messages.isEmpty)
        XCTAssertEqual(state.lastSeq, 11)
    }

    func testTheInitialStateHasEverythingAndSaysWhereEachSessionHadGotTo() throws {
        var builder = SessionState(id: "builder", name: "Builder", color: "#F2A633")
        builder.apply(EventEnvelope(seq: 1, event: .conversationStarted(conversationID: "b1")))
        builder.apply(EventEnvelope(seq: 2, event: .subagentStarted(Subagent(id: "s1", task: "Fetch the bricks"))))
        let shed = LotItem(id: "buildings/shed.md", category: .building, kind: "shed", name: "Shed", area: LotArea(x: 40, y: 40))
        let initial = InitialState(
            sessions: [builder, SessionState(id: "gardener", name: "Gardener")],
            lot: Lot(revision: 2, items: [shed]),
            usage: Usage(revision: 1)
        )
        let data = try JSONEncoder().encode(initial)
        XCTAssertEqual(try JSONDecoder().decode(InitialState.self, from: data), initial)

        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["sessions", "lot", "usage"])
        let sessions = try XCTUnwrap(json["sessions"] as? [[String: Any]])
        XCTAssertEqual(sessions.first?["conversation_id"] as? String, "b1")
        XCTAssertEqual(sessions.first?["last_seq"] as? Int, 2)

        // Without a lot or a usage, it has none of either.
        let bare = #"{"sessions":[]}"#
        XCTAssertEqual(try JSONDecoder().decode(InitialState.self, from: Data(bare.utf8)), InitialState(sessions: []))
    }
}

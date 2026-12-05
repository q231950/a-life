import ALifeAPI
import XCTest

/// Where a message came from: how it travels and how it is shown.
final class MessageOriginTests: XCTestCase {
    private func json(_ value: some Encodable) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    func testShownSpeaker() {
        XCTAssertEqual(Message(kind: .user, speaker: "You", text: "Hi").shownSpeaker, "You")
        XCTAssertEqual(Message(kind: .user, speaker: "You", text: "Hi", via: .siri).shownSpeaker, "You, through Siri")
        XCTAssertEqual(Message(kind: .user, speaker: "You", text: "Hi", via: .share).shownSpeaker, "You, through the share sheet")
        // An origin this version doesn't know is just you.
        XCTAssertEqual(Message(kind: .user, speaker: "You", text: "Hi", via: .unknown).shownSpeaker, "You")
        // The character's own name for its replies, and a*life's for its own.
        XCTAssertEqual(Message(kind: .agent, speaker: "Builder", text: "Done").shownSpeaker, "Builder")
        XCTAssertEqual(Message(kind: .user, speaker: Message.aLife, text: "please continue").shownSpeaker, "a*life")
        XCTAssertEqual(Message(kind: .agent, speaker: "Builder", text: "Done", via: .siri).shownSpeaker, "Builder")
    }

    func testAMessageTravelsWithItsOriginOrWithoutIt() throws {
        let through = Message(id: "m1", kind: .user, speaker: "You", text: "Build a cafe", via: .siri)
        XCTAssertEqual(try json(through)["via"] as? String, "siri")
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(through)), through)

        let plain = Message(id: "m2", kind: .user, speaker: "You", text: "Build a cafe")
        XCTAssertNil(try json(plain)["via"]) // left out
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(plain)), plain)

        // What older servers send.
        let old = #"{"id":"m3","kind":"user","speaker":"You","text":"Hi"}"#
        XCTAssertNil(try JSONDecoder().decode(Message.self, from: Data(old.utf8)).via)
    }

    func testAnOriginThisVersionDoesntKnowIsUnknown() throws {
        let future = #"{"id":"m3","kind":"user","speaker":"You","text":"Hi","via":"carrier-pigeon"}"#
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: Data(future.utf8)).via, .unknown)
    }

    func testTheMessageEventAndTheSnapshotCarryIt() throws {
        let message = Message(id: "m1", kind: .user, speaker: "You", text: "Hi", via: .share)
        let envelope = EventEnvelope(seq: 2, event: .message(message))
        XCTAssertEqual(try JSONDecoder().decode(EventEnvelope.self, from: JSONEncoder().encode(envelope)), envelope)
        var state = SessionState(id: "builder", name: "Builder")
        state.apply(EventEnvelope(seq: 1, event: .conversationStarted(conversationID: "c1")))
        state.apply(envelope)
        let decoded = try JSONDecoder().decode(SessionState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded.messages.first?.via, .share)
    }

    func testASendMessageRequestWithAndWithoutIdAndVia() throws {
        let full = SendMessageRequest(text: "Build a cafe", attachments: ["u1"], id: "11111111-1111-1111-1111-111111111111", via: .siri)
        let fullJSON = try json(full)
        XCTAssertEqual(fullJSON["id"] as? String, "11111111-1111-1111-1111-111111111111")
        XCTAssertEqual(fullJSON["via"] as? String, "siri")
        XCTAssertEqual(try JSONDecoder().decode(SendMessageRequest.self, from: JSONEncoder().encode(full)), full)

        // Left out when nil, so older servers read it as ever.
        let plain = try json(SendMessageRequest(text: "Hi"))
        XCTAssertEqual(Set(plain.keys), ["text"])
        let decoded = try JSONDecoder().decode(SendMessageRequest.self, from: Data(#"{"text":"Hi"}"#.utf8))
        XCTAssertNil(decoded.id)
        XCTAssertNil(decoded.via)
        let future = try JSONDecoder().decode(SendMessageRequest.self, from: Data(#"{"text":"Hi","via":"carrier-pigeon"}"#.utf8))
        XCTAssertEqual(future.via, .unknown)
    }

    func testSentMessage() throws {
        let sent = SentMessage(messageID: "m1", conversationID: "c1")
        let object = try json(sent)
        XCTAssertEqual(object["message_id"] as? String, "m1")
        XCTAssertEqual(object["conversation_id"] as? String, "c1")
        XCTAssertEqual(try JSONDecoder().decode(SentMessage.self, from: JSONEncoder().encode(sent)), sent)
        // Files with no text make no message.
        XCTAssertEqual(Set(try json(SentMessage(conversationID: "c1")).keys), ["conversation_id"])
        XCTAssertEqual(try JSONDecoder().decode(SentMessage.self, from: Data("{}".utf8)), SentMessage())
    }
}

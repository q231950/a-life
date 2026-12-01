import ALifeAPI
import XCTest

/// Files handed over in a conversation, as they travel and as they show in
/// it.
final class UploadTests: XCTestCase {
    private let screenshot = Upload(
        id: "u1", filename: "screenshot.png", contentType: "image/png", size: 245_760, speaker: "You",
        path: "/state/uploads/builder/c1/u1/screenshot.png", sharedAt: Date(timeIntervalSince1970: 1_800_000_000)
    )

    func testAnUploadTravelsInSnakeCaseWithItsTimeInSecondsSince1970() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601 // whatever the encoder's dates
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(screenshot)) as? [String: Any])
        XCTAssertEqual(json["content_type"] as? String, "image/png")
        XCTAssertEqual(json["shared_at"] as? Double, 1_800_000_000)
        XCTAssertEqual(json["size"] as? Int, 245_760)
        XCTAssertEqual(json["speaker"] as? String, "You")
        XCTAssertEqual(try JSONDecoder().decode(Upload.self, from: encoder.encode(screenshot)), screenshot)

        // Without a time, it still reads.
        let untimed = #"{"id":"u2","filename":"notes.txt","content_type":"text/plain","size":12,"speaker":"Builder","path":"/x/notes.txt"}"#
        XCTAssertNil(try JSONDecoder().decode(Upload.self, from: Data(untimed.utf8)).sharedAt)
    }

    func testTheUploadEventTravelsAsUpload() throws {
        let envelope = EventEnvelope(seq: 4, event: .uploaded(screenshot))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(envelope)) as? [String: Any])
        let event = try XCTUnwrap(json["event"] as? [String: Any])
        XCTAssertEqual(event["type"] as? String, "upload")
        XCTAssertEqual((event["upload"] as? [String: Any])?["filename"] as? String, "screenshot.png")
        XCTAssertEqual(try JSONDecoder().decode(EventEnvelope.self, from: JSONEncoder().encode(envelope)), envelope)
        XCTAssertEqual(SessionEvent.uploaded(screenshot).type, "upload")
    }

    func testUploadsAreInTheConversationWhereTheyWereHandedOver() throws {
        var state = SessionState(id: "builder", name: "Builder")
        let look = Message(id: "m1", kind: .user, speaker: "You", text: "Build this")
        let plan = Upload(id: "u2", filename: "plan.pdf", contentType: "application/pdf", size: 3_000_000, speaker: "Builder", path: "/x/plan.pdf")
        let done = Message(id: "m2", kind: .agent, speaker: "Builder", text: "Here's the plan.")
        let events: [SessionEvent] = [
            .conversationStarted(conversationID: "c1"),
            .uploaded(screenshot), // straight before the message it went with
            .message(look),
            .uploaded(plan), // the Builder hands one back
            .uploaded(plan), // a repeat changes nothing
            .message(done),
        ]
        for (index, event) in events.enumerated() {
            state.apply(EventEnvelope(seq: index + 1, event: event))
        }
        XCTAssertEqual(state.conversation, [.upload(screenshot), .message(look), .upload(plan), .message(done)])
        XCTAssertEqual(state.conversation.first?.id, "upload-u1")
        XCTAssertEqual(state.messages, [look, done]) // not messages

        // It survives a snapshot, with the entry's type said.
        let snapshot = try JSONEncoder().encode(state)
        XCTAssertEqual(try JSONDecoder().decode(SessionState.self, from: snapshot), state)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: snapshot) as? [String: Any])
        let entries = try XCTUnwrap(json["conversation"] as? [[String: Any]])
        XCTAssertEqual(entries.first?["type"] as? String, "upload")

        // A new conversation has none.
        state.apply(EventEnvelope(seq: 7, event: .conversationStarted(conversationID: "c2")))
        XCTAssertTrue(state.conversation.isEmpty)
    }

    func testAnEntryOfAKindThisVersionDoesntKnowIsSkippedBesideAnUpload() throws {
        // As a version from before uploads skips an upload entry, this one
        // skips whatever comes after them, and keeps the upload.
        let json = #"{"id":"builder","name":"Builder","status":"idle","messages":[],"approvals":[],"conversation":[{"type":"upload","upload":{"id":"u1","filename":"a.txt","content_type":"text/plain","size":3,"speaker":"You","path":"/x/a.txt"}},{"type":"hologram","shape":"cube"}],"last_seq":2}"#
        let state = try JSONDecoder().decode(SessionState.self, from: Data(json.utf8))
        XCTAssertEqual(state.conversation, [.upload(Upload(id: "u1", filename: "a.txt", contentType: "text/plain", size: 3, speaker: "You", path: "/x/a.txt"))])
    }

    func testAMessageLeavesOutItsAttachmentsWhenItHasNone() throws {
        let plain = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(SendMessageRequest(text: "Hi"))) as? [String: Any])
        XCTAssertEqual(plain.keys.sorted(), ["text"])
        let with = SendMessageRequest(text: "", attachments: ["u1", "u2"])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(with)) as? [String: Any])
        XCTAssertEqual(json["attachments"] as? [String], ["u1", "u2"])
        XCTAssertEqual(try JSONDecoder().decode(SendMessageRequest.self, from: JSONEncoder().encode(with)), with)
        // From a client from before uploads.
        XCTAssertEqual(try JSONDecoder().decode(SendMessageRequest.self, from: Data(#"{"text":"Hi"}"#.utf8)), SendMessageRequest(text: "Hi"))
    }

    func testTheLimitIsFifteenMegabytes() {
        XCTAssertEqual(Upload.maxSize, 15 * 1024 * 1024)
        XCTAssertFalse(Upload.isTooBig(15 * 1024 * 1024))
        XCTAssertTrue(Upload.isTooBig(15 * 1024 * 1024 + 1))
        XCTAssertEqual(Upload.tooBig("film.mov", size: 40 * 1024 * 1024), "“film.mov” is 40 MB; files can be 15 MB at most.")
    }

    func testSizesAreSaidAsPeopleSayThem() {
        XCTAssertEqual(Upload.describe(size: 1), "1 byte")
        XCTAssertEqual(Upload.describe(size: 512), "512 bytes")
        XCTAssertEqual(Upload.describe(size: 245_760), "240 KB")
        XCTAssertEqual(Upload.describe(size: 3_565_158), "3.4 MB")
        XCTAssertEqual(Upload.describe(size: 2 * 1024 * 1024), "2 MB")
    }

    func testOnlyPicturesClaudeTakesAreShownToItAsPictures() {
        XCTAssertTrue(screenshot.isInlineImage)
        let big = Upload(filename: "huge.png", contentType: "image/png", size: Upload.maxInlineImageSize + 1, speaker: "You", path: "/x")
        XCTAssertFalse(big.isInlineImage)
        let tiff = Upload(filename: "scan.tiff", contentType: "image/tiff", size: 1000, speaker: "You", path: "/x")
        XCTAssertFalse(tiff.isInlineImage)
        let jpeg = Upload(filename: "photo.JPG", contentType: "IMAGE/JPEG", size: 1000, speaker: "You", path: "/x")
        XCTAssertTrue(jpeg.isInlineImage)
    }
}

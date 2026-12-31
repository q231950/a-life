import XCTest
import ALifeAPI

/// The avatars on the wire: each one as `GET /v1/avatars` lists it, the
/// one a character wears in its session and its summary, `session.avatar`,
/// and choosing one with `PUT /v1/sessions/{id}/avatar`. The avatars
/// themselves are the server's, and tested there.
final class AvatarTests: XCTestCase {
    func testAnAvatarTravelsWithItsIdNameKindAndRows() throws {
        let bolt = Avatar(id: "bolt", name: "Bolt", kind: .robot, rows: ["#..", "..#", "..."])
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(bolt)) as? [String: Any]
        XCTAssertEqual(json?["id"] as? String, "bolt")
        XCTAssertEqual(json?["name"] as? String, "Bolt")
        XCTAssertEqual(json?["kind"] as? String, "robot")
        XCTAssertEqual(json?["rows"] as? [String], ["#..", "..#", "..."])
        XCTAssertEqual(try JSONDecoder().decode(Avatar.self, from: JSONEncoder().encode(bolt)), bolt)

        let fang = ###"{"id":"fang","name":"Fang","kind":"monster","rows":["##"]}"###
        XCTAssertEqual(try JSONDecoder().decode(Avatar.self, from: Data(fang.utf8)).kind, .monster)
        XCTAssertEqual(Avatar.Kind.allCases.map(\.title), ["Robots", "Monsters"])
    }

    func testPixelsAreTheInkedOnesFromTheTopLeft() {
        let avatar = Avatar(id: "dot", name: "Dot", kind: .robot, rows: ["#..", "..#", "..."])
        XCTAssertEqual(avatar.width, 3)
        XCTAssertEqual(avatar.height, 3)
        XCTAssertEqual(avatar.pixels, [
            Avatar.Pixel(x: 0, y: 0),
            Avatar.Pixel(x: 2, y: 1),
        ])
    }

    func testAChoiceIsAnIdOrNullForTheAgentsFiles() throws {
        XCTAssertEqual(String(decoding: try JSONEncoder().encode(AvatarChoiceRequest(avatar: "fang")), as: UTF8.self), #"{"avatar":"fang"}"#)
        XCTAssertEqual(String(decoding: try JSONEncoder().encode(AvatarChoiceRequest(avatar: nil)), as: UTF8.self), #"{"avatar":null}"#)
        XCTAssertNil(try JSONDecoder().decode(AvatarChoiceRequest.self, from: Data(#"{}"#.utf8)).avatar)
        XCTAssertEqual(try JSONDecoder().decode(AvatarChoiceRequest.self, from: Data(#"{"avatar":"bolt"}"#.utf8)).avatar, "bolt")
    }

    func testTheAvatarIsTheCharactersAndTravelsAsSnakeCase() throws {
        let event = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SessionEvent.avatarChanged("fang", fileAvatar: "bolt"))) as? [String: Any]
        XCTAssertEqual(event?["type"] as? String, "session.avatar")
        XCTAssertEqual(event?["avatar"] as? String, "fang")
        XCTAssertEqual(event?["file_avatar"] as? String, "bolt")
        for avatar in ["bolt", nil] {
            let data = try JSONEncoder().encode(EventEnvelope(seq: 1, event: .avatarChanged(avatar, fileAvatar: nil)))
            XCTAssertEqual(try JSONDecoder().decode(EventEnvelope.self, from: data).event, .avatarChanged(avatar, fileAvatar: nil))
        }

        var builder = SessionState(id: "builder", name: "Builder")
        builder.apply(EventEnvelope(seq: 1, event: .avatarChanged("fang", fileAvatar: "bolt")))
        XCTAssertEqual(builder.avatar, "fang")
        XCTAssertEqual(builder.fileAvatar, "bolt")
        // Starting over keeps it, and the agents file's.
        builder.apply(EventEnvelope(seq: 2, event: .conversationStarted(conversationID: "c2")))
        XCTAssertEqual(builder.avatar, "fang")
        XCTAssertEqual(builder.fileAvatar, "bolt")

        let snapshot = try JSONSerialization.jsonObject(with: JSONEncoder().encode(builder)) as? [String: Any]
        XCTAssertEqual(snapshot?["avatar"] as? String, "fang")
        XCTAssertEqual(snapshot?["file_avatar"] as? String, "bolt")
        XCTAssertEqual(try JSONDecoder().decode(SessionState.self, from: JSONEncoder().encode(builder)), builder)

        // Servers from before characters had avatars.
        let old = #"{"id":"b","name":"B","status":"idle","messages":[],"approvals":[],"last_seq":0}"#
        let decoded = try JSONDecoder().decode(SessionState.self, from: Data(old.utf8))
        XCTAssertNil(decoded.avatar)
        XCTAssertNil(decoded.fileAvatar)
    }

    func testTheSummarySaysTheAvatar() throws {
        var builder = SessionState(id: "builder", name: "Builder")
        builder.apply(EventEnvelope(seq: 1, event: .avatarChanged("fang", fileAvatar: nil)))
        let summary = AgentSummary(builder)
        XCTAssertEqual(summary.avatar, "fang")
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(summary)) as? [String: Any]
        XCTAssertEqual(json?["avatar"] as? String, "fang")
        XCTAssertEqual(try JSONDecoder().decode(AgentSummary.self, from: JSONEncoder().encode(summary)), summary)

        // Without one, it is left out.
        let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(AgentSummary(SessionState(id: "b", name: "B")))) as? [String: Any]
        XCTAssertNil(plain?["avatar"])
    }
}

import ALifeAPI
import XCTest

/// How a character is set up, on the wire and as text.
final class AgentConfigurationTests: XCTestCase {
    private let configuration = AgentConfiguration(
        id: "builder", name: "Builder", about: "Builds things", source: .builtIn,
        role: "You are the Builder.", permissionMode: "default", model: .haiku, fileModel: .opus,
        workspace: .init(kind: .aLife), helper: .init(name: "construction-worker", description: "Builds.", prompt: "You build.", tools: ["Read", "Write"]),
        extraDirectories: ["/uploads/builder"], tools: ["Bash", "Read"]
    )

    func testItTravelsWithItsWireNames() throws {
        let data = try JSONEncoder().encode(configuration)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["permission_mode"] as? String, "default")
        XCTAssertEqual(object["file_model"] as? String, "opus")
        XCTAssertEqual(object["extra_directories"] as? [String], ["/uploads/builder"])
        XCTAssertEqual(object["source"] as? String, "built-in")
        XCTAssertEqual((object["workspace"] as? [String: Any])?["kind"] as? String, "a-life")
        XCTAssertNil((object["helper"] as? [String: Any])?["model"]) // inherits
        XCTAssertEqual(try JSONDecoder().decode(AgentConfiguration.self, from: data), configuration)
    }

    func testWhatIsLeftOutIsNotThere() throws {
        let json = #"{"id":"a","name":"A","source":"added","role":"r","permission_mode":"plan","workspace":{"kind":"lot"},"helper":{"name":"h","description":"d","prompt":"p","tools":["Read"]}}"#
        let decoded = try JSONDecoder().decode(AgentConfiguration.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.source, .added)
        XCTAssertNil(decoded.tools)
        XCTAssertNil(decoded.model)
        XCTAssertEqual(decoded.extraDirectories, [])
    }

    func testTheTextHasTheInstructionsAndTheTools() {
        let text = configuration.text
        XCTAssertTrue(text.contains("You are the Builder."))
        XCTAssertTrue(text.contains("Tools: Bash, Read"))
        XCTAssertTrue(text.contains("Permission mode: default"))
        XCTAssertTrue(text.contains("Model in the agents file: opus"))
        XCTAssertTrue(text.contains("You build."))
        var unstarted = configuration
        unstarted.tools = nil
        XCTAssertTrue(unstarted.text.contains("not known until its session has started"))
    }
}

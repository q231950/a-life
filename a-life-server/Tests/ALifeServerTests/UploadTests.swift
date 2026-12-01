import ALifeClient
@testable import ALifeServer
import Vapor
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Files handed over in the conversations, both ways: kept for as long as
/// the conversation lasts, thrown away with it, and kept across a restart
/// for a character waiting for the usage limit.
final class UploadTests: XCTestCase {
    private var folders: [URL] = []

    override func tearDown() {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders = []
    }

    /// An empty folder of its own, thrown away after the test.
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("uploads-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        folders.append(folder)
        return folder
    }

    private func write(_ text: String, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    /// A file of `size` bytes that takes no room on disk.
    private func makeSparseFile(at file: URL, size: Int) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: nil))
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(size))
        try handle.close()
    }

    /// Hands `data` to the character `character` in `store`, as the route does.
    private func hand(_ data: Data, named filename: String, as contentType: String, to character: String, in store: UploadStore) async throws -> UploadStore.Stored {
        let reservation = try await store.reserve(filename: filename, contentType: contentType, for: character)
        try data.write(to: reservation.file)
        let upload = try await store.keep(reservation, size: data.count)
        let found = await store.find(upload.id, of: character)
        return try XCTUnwrap(found)
    }

    @discardableResult
    private func until(
        _ hub: SessionHub,
        _ description: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: (SessionState) -> Bool
    ) async -> SessionState {
        for _ in 0..<300 {
            let state = await hub.state
            if condition(state) { return state }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("timed out waiting for \(description)", file: file, line: line)
        return await hub.state
    }

    private func value(after flag: String, in arguments: [String]) -> String? {
        arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }

    private let started = #"{"type":"system","subtype":"init","session_id":"session-1","tools":["Bash","Read","Write"]}"#

    private static func isUpload(_ entry: ConversationEntry) -> Bool {
        if case .upload = entry { return true }
        return false
    }

    private func wrote(_ id: String = "toolu_write") -> String {
        #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"\#(id)","content":"File created successfully"}]},"parent_tool_use_id":null,"session_id":"session-1"}"#
    }

    private func result(_ text: String) -> String {
        #"{"type":"result","subtype":"success","is_error":false,"result":"\#(text)","session_id":"session-1"}"#
    }

    // MARK: The character and its files

    func testFilesAreHandedToTheCharacterAsPicturesAndAsWhereTheyAre() async throws {
        let store = UploadStore(directory: try temporaryFolder())
        let hub = SessionHub(id: "builder", name: "Builder")
        let claudeCode = FakeClaudeCode()
        let builder = ClaudeCharacter(.builder, hub: hub, claudeCode: claudeCode, logger: Logger(label: "test"), uploads: store)
        await builder.reset()
        let current = await store.conversation(of: "builder")
        let conversation = try XCTUnwrap(current)
        let state = await hub.state
        XCTAssertEqual(conversation, state.conversationID)

        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let sketch = try await hand(png, named: "sketch.png", as: "image/png", to: "builder", in: store)
        let plan = try await hand(Data("%PDF".utf8), named: "plan.pdf", as: "application/pdf", to: "builder", in: store)
        try await builder.handleMessage("Build this", attachments: [sketch, plan])

        // It can read them, and is told where to save what it hands back.
        let arguments = try XCTUnwrap(claudeCode.launches.first)
        let folder = try XCTUnwrap(value(after: "--add-dir", in: arguments))
        XCTAssertTrue(folder.hasSuffix("/builder/\(conversation)"))
        XCTAssertTrue(sketch.file.path.hasPrefix(folder))
        let prompt = try XCTUnwrap(value(after: "--append-system-prompt", in: arguments))
        XCTAssertTrue(prompt.contains("`construction-worker` agent")) // its role, as ever
        XCTAssertTrue(prompt.contains("To hand a file to the person, save it in \(folder)/for-you; it shows up in the conversation"))
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder + "/for-you", isDirectory: &isDirectory) && isDirectory.boolValue)

        // The picture as a picture, and a line for each file.
        let cli = try XCTUnwrap(claudeCode.clis.first)
        let content = try XCTUnwrap(cli.sent.last?["message"]?["content"]?.array)
        XCTAssertEqual(content.count, 2)
        XCTAssertEqual(content[0], [
            "type": "image",
            "source": ["type": "base64", "media_type": "image/png", "data": .string(png.base64EncodedString())],
        ])
        XCTAssertEqual(content[1], [
            "type": "text",
            "text": .string("Build this\n\nAttached: sketch.png (image/png, 4 bytes) at \(sketch.file.path)\nAttached: plan.pdf (application/pdf, 4 bytes) at \(plan.file.path)"),
        ])

        // In the conversation, each straight before what was said with it.
        let after = await hub.state
        XCTAssertEqual(after.conversation.map(\.id), ["upload-\(sketch.upload.id)", "upload-\(plan.upload.id)", "message-\(after.messages[0].id)"])
    }

    func testAFileAloneIsOnlyWhereItIs() async throws {
        let store = UploadStore(directory: try temporaryFolder())
        let hub = SessionHub(id: "builder", name: "Builder")
        let claudeCode = FakeClaudeCode()
        let builder = ClaudeCharacter(.builder, hub: hub, claudeCode: claudeCode, logger: Logger(label: "test"), uploads: store)
        await builder.reset()
        let plan = try await hand(Data("%PDF".utf8), named: "plan.pdf", as: "application/pdf", to: "builder", in: store)
        try await builder.handleMessage("", attachments: [plan])

        let content = try XCTUnwrap(claudeCode.clis.first?.sent.last?["message"]?["content"]?.array)
        XCTAssertEqual(content, [["type": "text", "text": .string("Attached: plan.pdf (application/pdf, 4 bytes) at \(plan.file.path)")]])
        // Nothing was said, so there's no message, only the file.
        let state = await hub.state
        XCTAssertTrue(state.messages.isEmpty)
        XCTAssertEqual(state.conversation, [.upload(plan.upload)])
        XCTAssertEqual(state.status, .running)
    }

    func testWithoutFilesWhatIsSaidIsPlainTextAsEver() {
        XCTAssertEqual(ClaudeCharacter.content("Hello", attachments: []), "Hello")
    }

    func testWhatTheCharacterSavesForYouIsHandedOver() async throws {
        let store = UploadStore(directory: try temporaryFolder())
        let hub = SessionHub(id: "builder", name: "Builder")
        let claudeCode = FakeClaudeCode()
        let builder = ClaudeCharacter(.builder, hub: hub, claudeCode: claudeCode, logger: Logger(label: "test"), uploads: store)
        await builder.reset()
        try await builder.handleMessage("Draw me a plan")
        let folder = URL(fileURLWithPath: try XCTUnwrap(value(after: "--add-dir", in: XCTUnwrap(claudeCode.launches.first))), isDirectory: true)
        let outbox = folder.appendingPathComponent("for-you", isDirectory: true)
        let cli = try XCTUnwrap(claudeCode.clis.first)
        cli.say(started)

        // It saves a plan for you, a film that's too big, and a folder.
        try write("A shed, 3 by 4.", to: outbox.appendingPathComponent("plan.md"))
        try makeSparseFile(at: outbox.appendingPathComponent("film.mov"), size: Upload.maxSize + 1)
        try FileManager.default.createDirectory(at: outbox.appendingPathComponent("drafts"), withIntermediateDirectories: true)
        cli.say(wrote())
        var state = await until(hub, "the plan") { $0.conversation.contains(where: Self.isUpload) }
        guard case .upload(let plan)? = state.conversation.last else { return XCTFail("\(state.conversation)") }
        XCTAssertEqual(plan.filename, "plan.md")
        XCTAssertEqual(plan.speaker, "Builder")
        XCTAssertEqual(plan.contentType, "text/markdown")
        XCTAssertEqual(plan.size, 15)
        // It is moved in with the others, and served from there.
        XCTAssertFalse(FileManager.default.fileExists(atPath: outbox.appendingPathComponent("plan.md").path))
        XCTAssertEqual(try String(contentsOfFile: plan.path, encoding: .utf8), "A shed, 3 by 4.")
        let found = await store.find(plan.id, of: "builder")
        XCTAssertEqual(found?.upload, plan)
        // What it couldn't hand over stays where it is.
        XCTAssertTrue(FileManager.default.fileExists(atPath: outbox.appendingPathComponent("film.mov").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outbox.appendingPathComponent("drafts").path))

        // Looked at again, the film isn't handed over, nor said again.
        cli.say(result("Here's the plan."))
        state = await until(hub, "the end of the turn") { $0.stopReason == .endTurn }
        XCTAssertEqual(state.conversation.filter(Self.isUpload).count, 1)

        // It is told about the film with what it is told next, once.
        try await builder.handleMessage("Thanks")
        let content = try XCTUnwrap(cli.sent.last?["message"]?["content"]?.array)
        let text = try XCTUnwrap(content.last?["text"]?.string)
        XCTAssertTrue(text.hasPrefix("(From a*life: “film.mov” is over 15 MB; files can be 15 MB at most. So it wasn't handed over, and is still in \(outbox.path).)"), text)
        XCTAssertTrue(text.hasSuffix("\n\nThanks"), text)
        try await builder.handleMessage("And another thing")
        XCTAssertEqual(cli.sent.last?["message"]?["content"], "And another thing")
    }

    func testStartingOverThrowsTheFilesAway() async throws {
        let store = UploadStore(directory: try temporaryFolder())
        let hub = SessionHub(id: "builder", name: "Builder")
        let builder = ClaudeCharacter(.builder, hub: hub, claudeCode: FakeClaudeCode(), logger: Logger(label: "test"), uploads: store)
        await builder.reset()
        let sketch = try await hand(Data("png".utf8), named: "sketch.png", as: "image/png", to: "builder", in: store)
        let folder = sketch.file.deletingLastPathComponent().deletingLastPathComponent()

        await builder.reset()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        let found = await store.find(sketch.upload.id, of: "builder")
        XCTAssertNil(found)
        let now = await store.conversation(of: "builder")
        let state = await hub.state
        XCTAssertEqual(now, state.conversationID)
    }

    // MARK: Cleaning up

    func testTheSweepKeepsOnlyTheConversationsThatCarryOn() async throws {
        let directory = try temporaryFolder()
        try write("kept", to: directory.appendingPathComponent("builder/kept/u1/plan.md"))
        try write("dead", to: directory.appendingPathComponent("builder/dead/u2/old.md"))
        try write("dead", to: directory.appendingPathComponent("painter/gone/u3/old.md"))
        try write("not ours", to: directory.appendingPathComponent("notes.txt"))
        let store = UploadStore(directory: directory)

        let (conversations, bytes) = await store.sweep(keeping: ["builder": "kept"])
        XCTAssertEqual(conversations, 2)
        XCTAssertEqual(bytes, 8)
        let fileManager = FileManager.default
        XCTAssertTrue(fileManager.fileExists(atPath: directory.appendingPathComponent("builder/kept/u1/plan.md").path))
        XCTAssertFalse(fileManager.fileExists(atPath: directory.appendingPathComponent("builder/dead").path))
        XCTAssertFalse(fileManager.fileExists(atPath: directory.appendingPathComponent("painter").path)) // nothing left of it
        XCTAssertTrue(fileManager.fileExists(atPath: directory.appendingPathComponent("notes.txt").path))
    }

    func testAnAgentThatLeavesTakesItsFilesWithIt() async throws {
        let directory = try temporaryFolder()
        let store = UploadStore(directory: directory)
        await store.begin("c1", for: "painter")
        let picture = try await hand(Data("png".utf8), named: "a.png", as: "image/png", to: "painter", in: store)
        await store.remove(character: "painter")
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("painter").path))
        let found = await store.find(picture.upload.id, of: "painter")
        XCTAssertNil(found)
    }

    func testNamesAreMadeSafeToKeep() {
        XCTAssertEqual(UploadStore.sanitised("../../etc/passwd"), "passwd")
        XCTAssertEqual(UploadStore.sanitised(".hidden"), "hidden")
        XCTAssertEqual(UploadStore.sanitised(""), "upload")
        XCTAssertEqual(UploadStore.sanitised("C:\\Users\\me\\shot.png"), "shot.png")
        XCTAssertTrue(UploadStore.isSafe("8D2E-41aa_b"))
        XCTAssertFalse(UploadStore.isSafe("../builder"))
        XCTAssertEqual(UploadStore.contentType(of: "shot.PNG"), "image/png")
        XCTAssertEqual(UploadStore.contentType(of: "notes.md"), "text/markdown")
        XCTAssertEqual(UploadStore.contentType(of: "blob"), "application/octet-stream")
    }

    // MARK: Waiting for the usage limit

    func testAWaitingCharacterCarriesOnWithItsFilesAfterARestart() async throws {
        let state = try temporaryFolder()
        let uploadsDirectory = state.appendingPathComponent("uploads", isDirectory: true)
        let continuesFile = state.appendingPathComponent("continues.json")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let resetsAt = start.addingTimeInterval(3 * 3600)
        let clock = TestClock(start)

        // The Builder is handed a sketch, and runs into the 5-hour limit.
        let store = UploadStore(directory: uploadsDirectory)
        let hub = SessionHub(id: "builder", name: "Builder")
        let claudeCode = FakeClaudeCode()
        let builder = ClaudeCharacter(
            .builder, hub: hub, claudeCode: claudeCode, logger: Logger(label: "test"),
            continues: PendingContinues(file: continuesFile), clock: clock, uploads: store
        )
        await builder.reset()
        let current = await store.conversation(of: "builder")
        let conversation = try XCTUnwrap(current)
        let sketch = try await hand(Data("png".utf8), named: "sketch.png", as: "image/png", to: "builder", in: store)
        try await builder.handleMessage("Build this", attachments: [sketch])
        let cli = try XCTUnwrap(claudeCode.clis.first)
        cli.say(started)
        cli.say(#"{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":\#(Int(resetsAt.timeIntervalSince1970)),"rateLimitType":"five_hour"},"session_id":"session-1"}"#)
        cli.say(#"{"type":"result","subtype":"success","is_error":true,"result":"You've hit your session limit · resets 3pm","session_id":"session-1"}"#)
        await until(hub, "the limit") { $0.stopReason == .usageLimit }

        // continues.json says whose files they are.
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: continuesFile)) as? [[String: Any]])
        XCTAssertEqual(saved.first?["conversation_id"] as? String, conversation)
        await builder.shutdown()

        // The server starts again: another conversation's files are dead,
        // and go; the Builder's are kept.
        try write("dead", to: uploadsDirectory.appendingPathComponent("birdwatcher/old/u9/notes.md"))
        let continues = PendingContinues(file: continuesFile)
        let loaded = await continues.all
        let entry = try XCTUnwrap(loaded["builder"])
        XCTAssertEqual(entry.conversationID, conversation)
        let restartedStore = UploadStore(directory: uploadsDirectory)
        await restartedStore.sweep(keeping: ["builder": conversation])
        XCTAssertTrue(FileManager.default.fileExists(atPath: sketch.file.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: uploadsDirectory.appendingPathComponent("birdwatcher").path))

        // As configure does: a fresh conversation for the front ends, then
        // carrying on, with the files of the one it was in.
        let laterClock = TestClock(resetsAt)
        let newHub = SessionHub(id: "builder", name: "Builder")
        let newClaudeCode = FakeClaudeCode()
        let restarted = ClaudeCharacter(
            .builder, hub: newHub, claudeCode: newClaudeCode, logger: Logger(label: "test"),
            continues: continues, clock: laterClock, uploads: restartedStore
        )
        await restarted.reset()
        await restarted.carryOn(after: entry)
        let now = await restartedStore.conversation(of: "builder")
        XCTAssertEqual(now, conversation)
        let newState = await newHub.state
        XCTAssertNotEqual(newState.conversationID, conversation) // a new one, as far as the front ends know
        XCTAssertTrue(FileManager.default.fileExists(atPath: sketch.file.path))

        laterClock.advance(to: resetsAt.addingTimeInterval(60))
        await until(newHub, "it to carry on") { $0.status == .running }
        let resumed = try XCTUnwrap(newClaudeCode.launches.first)
        XCTAssertEqual(value(after: "--resume", in: resumed), "session-1")
        XCTAssertEqual(value(after: "--add-dir", in: resumed), sketch.file.deletingLastPathComponent().deletingLastPathComponent().path)

        // What it hands over now is in that conversation too, and served.
        let found = await restartedStore.find(sketch.upload.id, of: "builder")
        XCTAssertNil(found) // only what's handed over from here on is listed
        let reservation = try await restartedStore.reserve(filename: "more.png", contentType: "image/png", for: "builder")
        XCTAssertTrue(reservation.file.path.contains("/builder/\(conversation)/"))
        await restarted.shutdown()
    }

    func testTheServerKeepsAWaitingCharactersFilesWhenItStarts() async throws {
        let state = try temporaryFolder()
        let uploadsDirectory = state.appendingPathComponent("uploads", isDirectory: true)
        try write("kept", to: uploadsDirectory.appendingPathComponent("builder/waiting/u1/sketch.png"))
        try write("dead", to: uploadsDirectory.appendingPathComponent("builder/ended/u2/old.png"))
        try write("dead", to: uploadsDirectory.appendingPathComponent("engineer/ended/u3/old.png"))
        let resetsAt = Date().addingTimeInterval(3600)
        try Data(#"[{"character":"builder","claude_session_id":"session-1","conversation_id":"waiting","resets_at":\#(Int(resetsAt.timeIntervalSince1970))}]"#.utf8)
            .write(to: state.appendingPathComponent("continues.json"))

        let app = try await Application.make(Environment(name: "testing", arguments: ["vapor"]))
        try await configure(app, players: .claudeCode(FakeClaudeCode()), cast: [.builder, .engineer], stateDirectory: state)
        app.http.server.configuration.hostname = "127.0.0.1"
        app.http.server.configuration.port = 0
        try await app.startup()
        let port = try XCTUnwrap(app.http.server.shared.localAddress?.port)
        let client = ALifeServerClient(baseURL: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)")), urlSession: URLSession(configuration: .ephemeral))

        XCTAssertTrue(FileManager.default.fileExists(atPath: uploadsDirectory.appendingPathComponent("builder/waiting/u1/sketch.png").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: uploadsDirectory.appendingPathComponent("builder/ended").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: uploadsDirectory.appendingPathComponent("engineer/ended").path))

        // What you hand the Builder now goes with the files it carries on with.
        let upload = try await client.upload(Data("plan".utf8), filename: "plan.md", contentType: "text/markdown", to: "builder")
        XCTAssertTrue(upload.path.hasPrefix(uploadsDirectory.appendingPathComponent("builder/waiting").path), upload.path)
        // The Engineer's go in its new conversation's.
        let engineer = try await client.state(of: "engineer")
        let other = try await client.upload(Data("x".utf8), filename: "x.txt", contentType: "text/plain", to: "engineer")
        XCTAssertTrue(other.path.contains("/engineer/\(try XCTUnwrap(engineer.conversationID))/"), other.path)

        try await app.asyncShutdown()
    }
}

/// The routes, against the real server with the dummy characters.
@MainActor
final class UploadRouteTests: XCTestCase {
    private var app: Application!
    private var client: ALifeServerClient!
    private var uploadsDirectory: URL!

    override func setUp() async throws {
        uploadsDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("uploads-\(UUID().uuidString)", isDirectory: true)
        app = try await Application.make(Environment(name: "testing", arguments: ["vapor"]))
        try await configure(app, players: .dummies(step: .milliseconds(20)), cast: [.birdwatcher, .builder], uploadsDirectory: uploadsDirectory)
        app.http.server.configuration.hostname = "127.0.0.1"
        app.http.server.configuration.port = 0
        try await app.startup()
        let port = try XCTUnwrap(app.http.server.shared.localAddress?.port)
        client = ALifeServerClient(baseURL: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)")), urlSession: URLSession(configuration: .ephemeral))
    }

    override func tearDown() async throws {
        try await app.asyncShutdown()
        try? FileManager.default.removeItem(at: uploadsDirectory)
    }

    func testAFileIsInTheConversationWhereItWasSentAndCanBeFetched() async throws {
        let sketch = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        let upload = try await client.upload(sketch, filename: "sketch.png", contentType: "image/png", to: "birdwatcher")
        XCTAssertEqual(upload.filename, "sketch.png")
        XCTAssertEqual(upload.contentType, "image/png")
        XCTAssertEqual(upload.size, sketch.count)
        XCTAssertEqual(upload.speaker, "You")
        XCTAssertTrue(upload.path.hasPrefix(uploadsDirectory.appendingPathComponent("birdwatcher").path))

        // Not in the conversation until it is sent.
        var state = try await client.state(of: "birdwatcher")
        XCTAssertTrue(state.conversation.isEmpty)

        try await client.sendMessage("What bird is this?", attachments: [upload.id], to: "birdwatcher")
        state = try await client.state(of: "birdwatcher")
        XCTAssertEqual(state.conversation.prefix(2).map(\.id), ["upload-\(upload.id)", "message-\(state.messages[0].id)"])

        // Fetched, it is as it was, with its type.
        let (data, response) = try await URLSession(configuration: .ephemeral).data(from: client.uploadURL(upload.id, in: "birdwatcher"))
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type"), "image/png")
        XCTAssertEqual(data, sketch)
        let fetched = try await client.uploadedFile(upload.id, in: "birdwatcher")
        XCTAssertEqual(fetched, sketch)

        // Not from another character's conversation.
        do {
            _ = try await client.uploadedFile(upload.id, in: "builder")
            XCTFail("expected a 404")
        } catch let error as ALifeClientError {
            XCTAssertEqual(error, .server(status: 404, reason: "No such file in this conversation"))
        }
    }

    func testFilesAloneCanBeSent() async throws {
        let upload = try await client.upload(Data("notes".utf8), filename: "notes.txt", contentType: "text/plain", to: "birdwatcher")
        try await client.sendMessage("", attachments: [upload.id], to: "birdwatcher")
        let state = try await client.state(of: "birdwatcher")
        XCTAssertEqual(state.conversation.first, .upload(upload))
    }

    func testAFileOverFifteenMegabytesIsRefused() async throws {
        do {
            _ = try await client.upload(Data(count: Upload.maxSize + 1), filename: "film.mov", contentType: "video/quicktime", to: "builder")
            XCTFail("expected a 413")
        } catch let error as ALifeClientError {
            XCTAssertEqual(error, .server(status: 413, reason: "“film.mov” is over 15 MB; files can be 15 MB at most."))
        } catch is URLError {
            // Refused before the client had sent it all, the connection can
            // close under it: refused all the same.
        }
        // Nothing of it is kept.
        let kept = FileManager.default.enumerator(atPath: uploadsDirectory.path)?.allObjects.compactMap { $0 as? String }.filter { $0.hasSuffix("film.mov") } ?? []
        XCTAssertTrue(kept.isEmpty, "\(kept)")

        // Exactly 15 MB is fine.
        let largest = try await client.upload(Data(count: Upload.maxSize), filename: "largest.bin", contentType: "application/octet-stream", to: "builder")
        XCTAssertEqual(largest.size, Upload.maxSize)
    }

    func testAnUploadTheConversationDoesntHaveIsRefused() async throws {
        do {
            try await client.sendMessage("Look", attachments: ["nope"], to: "builder")
            XCTFail("expected a 400")
        } catch let error as ALifeClientError {
            XCTAssertEqual(error, .server(status: 400, reason: "There's no upload nope in this conversation. Upload it again."))
        }
        // Nor one uploaded for someone else.
        let upload = try await client.upload(Data("x".utf8), filename: "x.txt", contentType: "text/plain", to: "birdwatcher")
        do {
            try await client.sendMessage("Look", attachments: [upload.id], to: "builder")
            XCTFail("expected a 400")
        } catch let error as ALifeClientError {
            XCTAssertEqual(error, .server(status: 400, reason: "There's no upload \(upload.id) in this conversation. Upload it again."))
        }
        let state = try await client.state(of: "builder")
        XCTAssertTrue(state.conversation.isEmpty)
    }

    func testStartingOverThrowsTheFilesAway() async throws {
        let upload = try await client.upload(Data("x".utf8), filename: "x.txt", contentType: "text/plain", to: "builder")
        XCTAssertTrue(FileManager.default.fileExists(atPath: upload.path))
        try await client.startOver("builder")
        XCTAssertFalse(FileManager.default.fileExists(atPath: upload.path))
        do {
            _ = try await client.uploadedFile(upload.id, in: "builder")
            XCTFail("expected a 404")
        } catch let error as ALifeClientError {
            XCTAssertEqual(error, .server(status: 404, reason: "No such file in this conversation"))
        }
        do {
            try await client.sendMessage("Look", attachments: [upload.id], to: "builder")
            XCTFail("expected a 400")
        } catch let error as ALifeClientError {
            XCTAssertEqual(error, .server(status: 400, reason: "There's no upload \(upload.id) in this conversation. Upload it again."))
        }
    }
}

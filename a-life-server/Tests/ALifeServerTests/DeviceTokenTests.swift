@testable import ALifeServer
import Vapor
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The device tokens: the file `add-device` and `remove-device` keep them
/// in, the commands, and the server asking for them, with the dummy
/// characters over HTTP on a local port.
final class DeviceTokenTests: XCTestCase {
    private var state: URL!

    override func setUp() async throws {
        state = FileManager.default.temporaryDirectory.appendingPathComponent("a-life-state-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: state)
    }

    private var file: URL { DeviceTokens.file(in: state) }

    /// Adds a device called `name` to the state directory, and returns its token.
    private func add(_ name: String) throws -> String {
        try DeviceTokens.add(named: name, to: file)
    }

    /// The permissions of `file`, such as `0o600`.
    private func permissions(of file: URL) throws -> Int? {
        (try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue
    }

    /// Runs `body` against a server that asks for the device tokens in the
    /// state directory, and its URL.
    private func withServer(_ body: (URL) async throws -> Void) async throws {
        let app = try await Application.make(Environment(name: "testing", arguments: ["vapor"]))
        do {
            let gate = try DeviceTokenGate(state: state, logger: app.logger)
            try await configure(
                app, players: .dummies(step: .milliseconds(20)), cast: [.builder], deviceTokens: gate,
                deviceTokenWatchInterval: .milliseconds(100)
            )
            app.http.server.configuration.hostname = "127.0.0.1"
            app.http.server.configuration.port = 0
            try await app.startup()
            let port = try XCTUnwrap(app.http.server.shared.localAddress?.port)
            try await body(try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)")))
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    private func request(
        _ path: String, method: String = "GET", authorization: String? = nil, base: URL, body: String? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 5
        if let authorization { request.setValue(authorization, forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(body.utf8)
        }
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        return (data, try XCTUnwrap(response as? HTTPURLResponse))
    }

    /// An event stream, followed until it ends or is cancelled.
    private final class EventStream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var _status: Int?
        private var _ended = false
        private var _error: Error?
        private var session: URLSession?

        /// The response's status, once it is in.
        var status: Int? { lock.withLock { _status } }
        /// Whether the stream has ended, and how.
        var ended: Bool { lock.withLock { _ended } }
        var error: Error? { lock.withLock { _error } }

        init(_ path: String, token: String, base: URL) {
            super.init()
            var request = URLRequest(url: base.appendingPathComponent(path))
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            // Longer than the test waits, shorter than the server's pings.
            request.timeoutInterval = 12
            let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
            self.session = session
            session.dataTask(with: request).resume()
        }

        func urlSession(
            _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            lock.withLock { _status = (response as? HTTPURLResponse)?.statusCode }
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            lock.withLock {
                _ended = true
                _error = error
            }
        }

        func cancel() {
            session?.invalidateAndCancel()
            session = nil
        }
    }

    /// Waits until `condition` holds, for five seconds at most.
    private func wait(for what: String, until condition: () async -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out waiting for \(what)")
    }

    // MARK: The server

    /// Every kind of route: a read, a stream, a write, a nested group, a
    /// blueprint and a file.
    private let paths: [(method: String, path: String, body: String?)] = [
        ("GET", "v1/init", nil),
        ("GET", "v1/sessions", nil),
        ("GET", "v1/agents", nil),
        ("GET", "v1/agents/builder/configuration", nil),
        ("GET", "v1/sessions/events", nil),
        ("GET", "v1/sessions/builder", nil),
        ("GET", "v1/sessions/builder/events", nil),
        ("POST", "v1/sessions/builder/messages", #"{"text":"Hello"}"#),
        ("POST", "v1/sessions/builder/interrupt", nil),
        ("POST", "v1/sessions/builder/reset", nil),
        ("PUT", "v1/sessions/builder/model", #"{"model":null}"#),
        ("GET", "v1/models", nil),
        ("PUT", "v1/sessions/builder/avatar", #"{"avatar":null}"#),
        ("GET", "v1/avatars", nil),
        ("GET", "v1/lot", nil),
        ("GET", "v1/lot/events", nil),
        ("POST", "v1/lot/blueprints", #"{"kind":"shed","area":{"x":2,"y":2,"width":2,"depth":2}}"#),
        ("DELETE", "v1/lot/blueprints/shed", nil),
        ("GET", "v1/usage", nil),
        ("GET", "v1/usage/events", nil),
        ("GET", "v1/voice/bundle.json", nil),
        ("GET", "v1/deploy", nil),
        ("POST", "v1/deploy", nil),
        ("DELETE", "v1/devices/abcdef0123456789", nil),
    ]

    func testWithNoDevicesEveryRouteRefusesEveryRequest() async throws {
        try await withServer { base in
            for authorization in [nil, "Bearer anything"] {
                for route in paths {
                    let (data, response) = try await request(route.path, method: route.method, authorization: authorization, base: base, body: route.body)
                    XCTAssertEqual(response.statusCode, 401, "\(route.method) \(route.path)")
                    XCTAssertEqual(response.value(forHTTPHeaderField: "WWW-Authenticate"), "Bearer", "\(route.method) \(route.path)")
                    // Decoded, since JSON may write the reason's `/` as `\/`.
                    let refusal = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                    XCTAssertEqual(refusal?["reason"] as? String, DeviceTokens.reason, "\(route.method) \(route.path)")
                }
            }
        }
    }

    func testEveryRouteRefusesARequestWithoutAToken() async throws {
        _ = try add("iphone")
        try await withServer { base in
            for route in paths {
                let (_, response) = try await request(route.path, method: route.method, base: base, body: route.body)
                XCTAssertEqual(response.statusCode, 401, "\(route.method) \(route.path)")
                XCTAssertEqual(response.value(forHTTPHeaderField: "WWW-Authenticate"), "Bearer", "\(route.method) \(route.path)")
            }
        }
    }

    func testAWrongTokenIsRefusedToo() async throws {
        let token = try add("iphone")
        try await withServer { base in
            for authorization in [
                "Bearer wrong", "Bearer \(token)x", "Bearer \(token.dropLast())", "Bearer ", "Basic \(token)", token,
                "Bearer \(DeviceTokens.hex(DeviceTokens.hash(token)))", // its hash is no good either
            ] {
                for route in paths {
                    let (_, response) = try await request(route.path, method: route.method, authorization: authorization, base: base, body: route.body)
                    XCTAssertEqual(response.statusCode, 401, "\(authorization) for \(route.method) \(route.path)")
                }
            }
        }
    }

    func testWithATokenRoutesAnswerAsEver() async throws {
        _ = try add("mac")
        let token = try add("iphone")
        try await withServer { base in
            let authorization = "Bearer \(token)"
            let (_, sessions) = try await request("v1/sessions", authorization: authorization, base: base)
            XCTAssertEqual(sessions.statusCode, 200)
            let (_, one) = try await request("v1/sessions/builder", authorization: authorization, base: base)
            XCTAssertEqual(one.statusCode, 200)
            let (_, missing) = try await request("v1/sessions/nobody", authorization: authorization, base: base)
            XCTAssertEqual(missing.statusCode, 404)
            let (_, sent) = try await request(
                "v1/sessions/builder/messages", method: "POST", authorization: authorization, base: base, body: #"{"text":"Hello"}"#
            )
            XCTAssertEqual(sent.statusCode, 202)
            let (_, avatars) = try await request("v1/avatars", authorization: authorization, base: base)
            XCTAssertEqual(avatars.statusCode, 200)
        }
    }

    func testTheEventStreamsNeedATokenToo() async throws {
        let token = try add("iphone")
        try await withServer { base in
            // Without it, a stream is refused at once, not opened.
            let (_, refused) = try await request("v1/sessions/builder/events", base: base)
            XCTAssertEqual(refused.statusCode, 401)

            // With it, the stream opens.
            let stream = EventStream("v1/sessions/builder/events", token: token, base: base)
            defer { stream.cancel() }
            await wait(for: "the stream to open") { stream.status != nil }
            XCTAssertEqual(stream.status, 200)
        }
    }

    func testHealthIsOpenAndSaysATokenIsNeeded() async throws {
        try await withServer { base in
            let (data, response) = try await request("health", base: base)
            XCTAssertEqual(response.statusCode, 200)
            let health = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(health["status"] as? String, "ok")
            XCTAssertEqual(health["token_required"] as? Bool, true)
        }
    }

    func testADeviceAddedWhileTheServerRunsIsLetInAtOnce() async throws {
        try await withServer { base in
            let token = try add("light-phone")
            let (_, response) = try await request("v1/agents", authorization: "Bearer \(token)", base: base)
            XCTAssertEqual(response.statusCode, 200)
        }
    }

    func testTakingADeviceAwayRefusesItAndClosesItsStreamsAtOnce() async throws {
        let lost = try add("lost-phone")
        let kept = try add("mac")
        try await withServer { base in
            let streams = ["v1/sessions/events", "v1/sessions/builder/events", "v1/lot/events", "v1/usage/events"]
            let lostStreams = streams.map { EventStream($0, token: lost, base: base) }
            let keptStream = EventStream("v1/sessions/builder/events", token: kept, base: base)
            defer { (lostStreams + [keptStream]).forEach { $0.cancel() } }
            for stream in lostStreams + [keptStream] {
                await wait(for: "the streams to open") { stream.status != nil }
                XCTAssertEqual(stream.status, 200)
            }

            XCTAssertEqual(RemoveDevice.run(name: "lost-phone", environment: ["ALIFE_STATE_DIR": state.path]).succeeded, true)

            // Its requests are refused straight away...
            let (_, refused) = try await request("v1/agents", authorization: "Bearer \(lost)", base: base)
            XCTAssertEqual(refused.statusCode, 401)
            // ...and its streams end, well before the next ping.
            for (path, stream) in zip(streams, lostStreams) {
                await wait(for: "\(path) to end") { stream.ended }
                XCTAssertNil(stream.error, path)
            }
            // The other device carries on.
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertFalse(keptStream.ended)
            let (_, allowed) = try await request("v1/agents", authorization: "Bearer \(kept)", base: base)
            XCTAssertEqual(allowed.statusCode, 200)
        }
    }

    // MARK: The gate

    func testTheGateEndsTheStreamsOfADeviceTakenAway() async throws {
        _ = try add("iphone")
        _ = try add("mac")
        let gate = try DeviceTokenGate(state: state)
        let devices = await gate.devices
        XCTAssertEqual(devices.map(\.name), ["iphone", "mac"])
        let iphone = await gate.revocation(of: devices[0])
        let mac = await gate.revocation(of: devices[1])

        try DeviceTokens.remove(named: "iphone", from: file)
        await gate.reload()
        for await _ in iphone {} // ends
        let left = await gate.devices
        XCTAssertEqual(left.map(\.name), ["mac"])

        // One for a device that is gone already ends at once.
        let gone = await gate.revocation(of: devices[0])
        for await _ in gone {}

        await gate.stop()
        for await _ in mac {} // ends with the server
    }

    func testLastUseIsNotedAtMostOnceAMinute() async throws {
        let token = try add("iphone")
        let gate = try DeviceTokenGate(state: state)
        let start = Date(timeIntervalSince1970: 1_763_820_000)
        let lastUsedFile = DeviceTokens.lastUsedFile(in: state)
        let hash = DeviceTokens.hex(DeviceTokens.hash(token))

        let device = await gate.device(for: token, at: start)
        XCTAssertEqual(device?.name, "iphone")
        XCTAssertEqual(DeviceTokens.readLastUsed(lastUsedFile), [hash: start])
        XCTAssertEqual(try permissions(of: lastUsedFile), 0o600)

        _ = await gate.device(for: token, at: start.addingTimeInterval(30))
        XCTAssertEqual(DeviceTokens.readLastUsed(lastUsedFile), [hash: start])

        _ = await gate.device(for: token, at: start.addingTimeInterval(61))
        XCTAssertEqual(DeviceTokens.readLastUsed(lastUsedFile), [hash: start.addingTimeInterval(61)])

        // A wrong token isn't noted at all.
        let wrong = await gate.device(for: "wrong", at: start.addingTimeInterval(200))
        XCTAssertNil(wrong)
        XCTAssertEqual(DeviceTokens.readLastUsed(lastUsedFile), [hash: start.addingTimeInterval(61)])
    }

    func testAFileThatCantBeReadLetsNobodyIn() async throws {
        let token = try add("iphone")
        try Data("not json".utf8).write(to: file)
        // The server doesn't start with it...
        XCTAssertThrowsError(try DeviceTokenGate(state: state))

        // ...and a running one lets nobody in until it is fixed.
        try FileManager.default.removeItem(at: file)
        let again = try add("iphone")
        let gate = try DeviceTokenGate(state: state)
        let before = await gate.device(for: again)
        XCTAssertNotNil(before)
        try Data("{\"devices\":[{\"name\":\"iphone\"}]}".utf8).write(to: file)
        let after = await gate.device(for: again)
        XCTAssertNil(after)
        let old = await gate.device(for: token)
        XCTAssertNil(old)
    }

    func testWithoutAFileNobodyIsLetIn() async throws {
        let gate = try DeviceTokenGate(state: state)
        let devices = await gate.devices
        XCTAssertEqual(devices, [])
        let empty = await gate.device(for: "")
        XCTAssertNil(empty)
        let anything = await gate.device(for: "anything")
        XCTAssertNil(anything)
    }

    // MARK: The file

    func testAddingADeviceKeepsOnlyItsTokensHashInAPrivateFile() throws {
        let now = Date(timeIntervalSince1970: 1_763_820_000)
        let token = try DeviceTokens.add(named: "iphone", to: file, now: now)
        XCTAssertEqual(token.count, 64)
        XCTAssertTrue(token.allSatisfy { "0123456789abcdef".contains($0) })

        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(text.contains(token))
        XCTAssertEqual(try DeviceTokens.read(file), [
            DeviceToken(name: "iphone", tokenHash: DeviceTokens.hex(DeviceTokens.hash(token)), createdAt: now),
        ])
        XCTAssertEqual(try permissions(of: file), 0o600)

        // Each token is new.
        XCTAssertNotEqual(try add("mac"), token)
        XCTAssertEqual(try DeviceTokens.read(file).map(\.name), ["iphone", "mac"])
    }

    func testAFileThatWasReadableByOthersIsMadePrivate() throws {
        try DeviceTokens.write([], to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        _ = try add("iphone")
        XCTAssertEqual(try permissions(of: file), 0o600)
        // Nothing is left behind next to it.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: state.path), ["device-tokens.json"])
    }

    func testEachDeviceHasANameOfItsOwn() throws {
        _ = try add("iphone")
        XCTAssertThrowsError(try add("iphone")) { error in
            XCTAssertTrue("\(error)".contains("There's a device called iphone already"), "\(error)")
        }
        for name in ["", " ", "my phone", "-iphone", ".hidden", "iphone/2", "ïphone", String(repeating: "a", count: 65)] {
            XCTAssertThrowsError(try add(name), name)
        }
        for name in ["light-phone", "iPad_2", "mac.mini", "9", String(repeating: "a", count: 64)] {
            XCTAssertNoThrow(try add(name), name)
        }
        XCTAssertEqual(try DeviceTokens.read(file).filter { $0.name == "iphone" }.count, 1)
    }

    func testTakingADeviceAway() throws {
        _ = try add("iphone")
        _ = try add("mac")
        XCTAssertThrowsError(try DeviceTokens.remove(named: "ipad", from: file)) { error in
            XCTAssertTrue("\(error)".contains("The devices are: iphone, mac."), "\(error)")
        }
        XCTAssertEqual(try DeviceTokens.remove(named: "iphone", from: file).name, "iphone")
        XCTAssertEqual(try DeviceTokens.read(file).map(\.name), ["mac"])
        XCTAssertEqual(try permissions(of: file), 0o600)
    }

    func testHashingAndMatching() {
        XCTAssertEqual(DeviceTokens.hex(DeviceTokens.hash("abc")), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(DeviceTokens.bytes(hex: "00ff10"), [0x00, 0xff, 0x10])
        XCTAssertNil(DeviceTokens.bytes(hex: "abc"))
        XCTAssertNil(DeviceTokens.bytes(hex: "zz"))

        XCTAssertTrue(DeviceTokens.matches([1, 2, 3], [1, 2, 3]))
        XCTAssertFalse(DeviceTokens.matches([1, 2, 4], [1, 2, 3]))
        XCTAssertFalse(DeviceTokens.matches([1, 2], [1, 2, 3]))
        XCTAssertFalse(DeviceTokens.matches([1, 2, 3, 4], [1, 2, 3]))
        XCTAssertFalse(DeviceTokens.matches([], [1, 2, 3]))
        XCTAssertFalse(DeviceTokens.matches([1, 2, 3, 1, 2, 3], [1, 2, 3]))
    }

    // MARK: The commands

    func testTheCommandsSayWhatTheyDid() throws {
        let environment = ["ALIFE_STATE_DIR": state.path]
        let none = ListDevices.run(environment: environment)
        XCTAssertTrue(none.succeeded)
        XCTAssertTrue(none.said.hasPrefix("There are no devices in "), none.said)

        let added = AddDevice.run(name: "iphone", environment: environment, now: Date(timeIntervalSince1970: 1_763_820_000))
        XCTAssertTrue(added.succeeded, added.said)
        let device = try XCTUnwrap(DeviceTokens.read(file).first)
        // The token is said once, on a line of its own, and it is the one kept.
        let token = try XCTUnwrap(added.said.split(separator: "\n").map(String.init).first { $0.count == 64 })
        XCTAssertEqual(DeviceTokens.hex(DeviceTokens.hash(token)), device.tokenHash)

        let again = AddDevice.run(name: "iphone", environment: environment)
        XCTAssertFalse(again.succeeded)
        XCTAssertTrue(again.said.hasSuffix("Nothing was changed."), again.said)

        XCTAssertTrue(AddDevice.run(name: "light-phone", environment: environment, now: Date(timeIntervalSince1970: 1_763_823_600)).succeeded)
        try DeviceTokens.writeLastUsed([device.tokenHash: Date(timeIntervalSince1970: 1_763_823_600)], to: DeviceTokens.lastUsedFile(in: state))
        XCTAssertEqual(ListDevices.run(environment: environment).said, """
            iphone       added 2025-11-22T14:00:00Z, last used 2025-11-22T15:00:00Z
            light-phone  added 2025-11-22T15:00:00Z, not used yet
            """)

        XCTAssertTrue(RemoveDevice.run(name: "iphone", environment: environment).succeeded)
        XCTAssertFalse(RemoveDevice.run(name: "iphone", environment: environment).succeeded)
        XCTAssertEqual(try DeviceTokens.read(file).map(\.name), ["light-phone"])
    }

    // MARK: ALIFE_TOKEN

    func testTheServerWontStartWhileALIFE_TOKENIsSet() {
        XCTAssertNoThrow(try DeviceTokens.refuseRetiredToken(in: [:]))
        XCTAssertNoThrow(try DeviceTokens.refuseRetiredToken(in: ["ALIFE_TOKEN": ""]))
        XCTAssertNoThrow(try DeviceTokens.refuseRetiredToken(in: ["ALIFE_TOKEN": "  \n"]))
        XCTAssertThrowsError(try DeviceTokens.refuseRetiredToken(in: ["ALIFE_TOKEN": "abc123"])) { error in
            let said = "\(error)"
            XCTAssertTrue(said.contains("add-device"), said)
            XCTAssertTrue(said.contains("Device token"), said)
            XCTAssertTrue(said.contains("Take ALIFE_TOKEN out"), said)
        }
    }
}

import ALifeAPI
import ALifeClient
@testable import ALifeServer
import Vapor
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Deploying the server from the app: the request it leaves in the folder
/// it shares with its machine, what it reads back from the status file and
/// the log the machine writes, and both over HTTP with the client package.
final class DeployTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_798_000_000)
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("deploy-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// A clock the test moves on.
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var _now: Date
        init(_ now: Date) { _now = now }
        var now: Date { lock.withLock { _now } }
        func advance(by seconds: TimeInterval) { lock.withLock { _now = _now.addingTimeInterval(seconds) } }
    }

    private func deploys(clock: Clock, builtFrom: String? = "abc1234") -> Deploys {
        Deploys(directory: directory, builtFrom: builtFrom, now: { clock.now })
    }

    /// Writes the status file as `pull-and-build.sh` would.
    private func writeStatus(_ lines: String) throws {
        try Data(lines.utf8).write(to: directory.appendingPathComponent(Deploys.statusFile))
    }

    private var requestFile: URL { directory.appendingPathComponent(Deploys.requestFile) }

    // MARK: Without the folder

    func testWithoutTheFolderItCantBeDeployedFromTheApp() async throws {
        let deploys = Deploys(directory: nil, builtFrom: "abc1234")
        let status = await deploys.status()
        XCTAssertFalse(status.isAvailable)
        XCTAssertEqual(status.unavailableReason, "This server isn't set up to be deployed from the app. See Updating in a-life-server/README.md.")
        XCTAssertEqual(status.builtFrom, "abc1234")
        XCTAssertNil(status.last)
        do {
            _ = try await deploys.request()
            XCTFail("asked for a deploy with nowhere to ask")
        } catch let refusal as Deploys.Refusal {
            guard case .unavailable = refusal else { return XCTFail("\(refusal)") }
        }
    }

    func testAFolderThatIsntThereIsSaidSo() async throws {
        let missing = directory.appendingPathComponent("not-here", isDirectory: true)
        let status = await Deploys(directory: missing, builtFrom: nil).status()
        XCTAssertFalse(status.isAvailable)
        XCTAssertEqual(
            status.unavailableReason,
            "There's no folder at \(missing.path) for asking the server's machine to deploy. See Updating in a-life-server/README.md."
        )
    }

    func testTheSettingsComeFromTheEnvironment() async {
        let deploys = Deploys.fromEnvironment(["ALIFE_DEPLOY_DIR": directory.path, "ALIFE_COMMIT": "0123abc"])
        XCTAssertEqual(deploys.directory?.standardizedFileURL.path, directory.standardizedFileURL.path)
        XCTAssertEqual(deploys.builtFrom, "0123abc")
        // Empty is as good as not set.
        let none = Deploys.fromEnvironment(["ALIFE_DEPLOY_DIR": "", "ALIFE_COMMIT": ""])
        XCTAssertNil(none.directory)
        XCTAssertNil(none.builtFrom)
    }

    // MARK: Asking for one

    func testAskingLeavesARequestWithNothingButWhen() async throws {
        let clock = Clock(start)
        let deploys = deploys(clock: clock)
        var status = await deploys.status()
        XCTAssertTrue(status.isAvailable)
        XCTAssertNil(status.unavailableReason)
        XCTAssertNil(status.requestedAt)
        XCTAssertFalse(status.isUnderWay(at: start))

        status = try await deploys.request()
        XCTAssertEqual(status.requestedAt, start)
        XCTAssertTrue(status.isUnderWay(at: start))
        XCTAssertEqual(try String(contentsOf: requestFile, encoding: .utf8), "requested=1798000000\n")

        // Again, while the machine hasn't started it: refused.
        clock.advance(by: 60)
        do {
            _ = try await deploys.request()
            XCTFail("asked twice")
        } catch let refusal as Deploys.Refusal {
            guard case .underWay(let reason) = refusal else { return XCTFail("\(refusal)") }
            XCTAssertEqual(reason, "A deploy has been asked for already, and the server's machine hasn't started it yet.")
        }

        // One nobody picked up for long enough can be asked for again.
        clock.advance(by: DeployStatus.requestGoesStaleAfter)
        status = try await deploys.request()
        XCTAssertEqual(status.requestedAt, clock.now)
    }

    func testARequestWithoutATimeIsAsOldAsItsFile() async throws {
        try Data().write(to: requestFile)
        let status = await deploys(clock: Clock(start)).status()
        XCTAssertNotNil(status.requestedAt)
        XCTAssertLessThan(abs(status.requestedAt!.timeIntervalSinceNow), 60)
    }

    func testOneRunningKeepsAnotherFromBeingAskedFor() async throws {
        let clock = Clock(start)
        let deploys = deploys(clock: clock)
        try writeStatus("state=running\nstarted=\(Int(start.timeIntervalSince1970))\n")
        do {
            _ = try await deploys.request()
            XCTFail("asked while one runs")
        } catch let refusal as Deploys.Refusal {
            guard case .underWay(let reason) = refusal else { return XCTFail("\(refusal)") }
            XCTAssertEqual(reason, "A deploy is running already. Wait for it to finish.")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: requestFile.path))

        // One that has said it is running for hours is stuck.
        clock.advance(by: DeployStatus.runGoesStaleAfter + 1)
        _ = try await deploys.request()
        XCTAssertTrue(FileManager.default.fileExists(atPath: requestFile.path))
    }

    func testOnceTheLastHasFinishedAnotherCanBeAskedFor() async throws {
        let deploys = deploys(clock: Clock(start))
        try writeStatus("state=failed\nstarted=1797990000\nfinished=1797990600\nexit_code=1\n")
        let status = try await deploys.request()
        XCTAssertEqual(status.last?.state, .failed)
        XCTAssertEqual(status.requestedAt, start)
    }

    // MARK: What the machine says

    func testTheStatusFileIsRead() async throws {
        try writeStatus(
            """
            state=finished
            started=1797990000
            finished=1797990900
            commit=30cc68f0e1d2c3b4a5968778695a4b3c2d1e0f00
            exit_code=0
            message=Deployed 30cc68f. It runs = as it should.
            something_new=yes

            """
        )
        try Data("Pulling\nBuilding\nDeploy finished\n".utf8).write(to: directory.appendingPathComponent(Deploys.logFile))
        let status = await deploys(clock: Clock(start)).status()
        XCTAssertEqual(
            status.last,
            DeployRun(
                state: .finished,
                startedAt: Date(timeIntervalSince1970: 1_797_990_000),
                finishedAt: Date(timeIntervalSince1970: 1_797_990_900),
                commit: "30cc68f0e1d2c3b4a5968778695a4b3c2d1e0f00",
                exitCode: 0,
                message: "Deployed 30cc68f. It runs = as it should.",
                log: ["Pulling", "Building", "Deploy finished"]
            )
        )
        XCTAssertEqual(status.builtFrom, "abc1234")
    }

    func testWhatTheStatusFileLeavesOutIsntThere() {
        let run = Deploys.run(from: "state=running\nstarted=1797990000\nfinished=\ncommit=\nexit_code=\n")
        XCTAssertEqual(run, DeployRun(state: .running, startedAt: Date(timeIntervalSince1970: 1_797_990_000)))
        XCTAssertEqual(Deploys.run(from: "state=exploded").state, .unknown)
        XCTAssertEqual(Deploys.run(from: "").state, .unknown)
        XCTAssertNil(Deploys.lastRun(in: directory)) // no status file at all
    }

    func testOnlyTheLogsLastLinesAreSent() throws {
        let file = directory.appendingPathComponent(Deploys.logFile)
        let lines = (1...500).map { "line \($0)" }
        try Data((lines.joined(separator: "\n") + "\n\n").utf8).write(to: file)
        XCTAssertEqual(Deploys.logTail(of: file), Array(lines.suffix(Deploys.logLines)))
        XCTAssertEqual(Deploys.logTail(of: file, lines: 2), ["line 499", "line 500"])

        // A line written over as it went is what it ended as.
        try Data("Building 10%\rBuilding 50%\rBuilt\nDone\n".utf8).write(to: file)
        XCTAssertEqual(Deploys.logTail(of: file), ["Built", "Done"])

        // A long log is read from its end, and the line it was cut in left out.
        let long = String(repeating: "x", count: 100_000) + "\nthe end\n"
        try Data(long.utf8).write(to: file)
        XCTAssertEqual(Deploys.logTail(of: file), ["the end"])

        XCTAssertEqual(Deploys.logTail(of: directory.appendingPathComponent("nothing.log")), [])
    }

    // MARK: Over HTTP

    @MainActor
    func testTheAppAsksForADeployAndSeesHowItGoes() async throws {
        let app = try await Application.make(Environment(name: "testing", arguments: ["vapor"]))
        do {
            let clock = Clock(start)
            try await configure(app, players: .dummies(step: .milliseconds(20)), cast: [.builder], deploys: deploys(clock: clock))
            app.http.server.configuration.hostname = "127.0.0.1"
            app.http.server.configuration.port = 0
            try await app.startup()
            let port = try XCTUnwrap(app.http.server.shared.localAddress?.port)
            let baseURL = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)"))
            let client = ALifeServerClient(baseURL: baseURL, urlSession: URLSession(configuration: .ephemeral))

            var status = try await client.deployStatus()
            XCTAssertEqual(status, DeployStatus(isAvailable: true, builtFrom: "abc1234"))

            status = try await client.requestDeploy()
            XCTAssertEqual(status.requestedAt, start)
            XCTAssertTrue(FileManager.default.fileExists(atPath: requestFile.path))

            // Asked again before the machine has started it.
            do {
                _ = try await client.requestDeploy()
                XCTFail("asked twice")
            } catch let error as ALifeClientError {
                XCTAssertEqual(error, .server(status: 409, reason: "A deploy has been asked for already, and the server's machine hasn't started it yet."))
            }

            // The machine takes the request and starts.
            try FileManager.default.removeItem(at: requestFile)
            try writeStatus("state=running\nstarted=\(Int(start.timeIntervalSince1970) + 5)\n")
            status = try await client.deployStatus()
            XCTAssertNil(status.requestedAt)
            XCTAssertEqual(status.last?.state, .running)
            XCTAssertTrue(status.isUnderWay(at: start))

            // It fails, saying why.
            try writeStatus("state=failed\nstarted=1798000005\nfinished=1798000065\nexit_code=1\nmessage=git couldn't put your local changes back.\n")
            try Data("CONFLICT (content): Merge conflict in agents.yaml\n".utf8).write(to: directory.appendingPathComponent(Deploys.logFile))
            status = try await client.deployStatus()
            XCTAssertFalse(status.isUnderWay(at: start))
            XCTAssertEqual(status.last?.exitCode, 1)
            XCTAssertEqual(status.last?.message, "git couldn't put your local changes back.")
            XCTAssertEqual(status.last?.log, ["CONFLICT (content): Merge conflict in agents.yaml"])
        } catch {
            XCTFail("\(error)")
        }
        try await app.asyncShutdown()
    }

    @MainActor
    func testAServerThatCantBeDeployedSaysSo() async throws {
        let app = try await Application.make(Environment(name: "testing", arguments: ["vapor"]))
        do {
            try await configure(app, players: .dummies(step: .milliseconds(20)), cast: [.builder])
            app.http.server.configuration.hostname = "127.0.0.1"
            app.http.server.configuration.port = 0
            try await app.startup()
            let port = try XCTUnwrap(app.http.server.shared.localAddress?.port)
            let client = ALifeServerClient(baseURL: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)")), urlSession: URLSession(configuration: .ephemeral))

            let status = try await client.deployStatus()
            XCTAssertFalse(status.isAvailable)
            do {
                _ = try await client.requestDeploy()
                XCTFail("asked a server that can't be deployed")
            } catch let error as ALifeClientError {
                guard case .server(let code, _) = error else { return XCTFail("\(error)") }
                XCTAssertEqual(code, 503)
            }
        } catch {
            XCTFail("\(error)")
        }
        try await app.asyncShutdown()
    }
}

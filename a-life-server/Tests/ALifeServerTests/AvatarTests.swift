import ALifeAPI
import ALifeClient
@testable import ALifeServer
import Vapor
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The avatars: the catalogue the server keeps, `GET /v1/avatars`, the
/// agents file's `avatar`, and choosing one in a front end, which every
/// front end sees and `avatars.json` keeps.
final class AvatarTests: XCTestCase {
    // MARK: The catalogue

    func testThereAreEightRobotsAndEightMonsters() {
        let all = AvatarCatalogue.all
        XCTAssertEqual(all.count, 16)
        XCTAssertEqual(AvatarCatalogue.robots.count, 8)
        XCTAssertEqual(AvatarCatalogue.monsters.count, 8)
        XCTAssertTrue(AvatarCatalogue.robots.allSatisfy { $0.kind == .robot })
        XCTAssertTrue(AvatarCatalogue.monsters.allSatisfy { $0.kind == .monster })
        // The robots first, then the monsters.
        XCTAssertEqual(all.map(\.id), [
            "bolt", "gearhead", "sentry", "blinky", "rivet", "tin", "sparky", "chip",
            "fang", "grub", "peeper", "inky", "gloop", "grumble", "spike", "boo",
        ])
    }

    func testEveryAvatarIsWellFormed() {
        XCTAssertEqual(AvatarCatalogue.problems(), [])
        let allowed: Set<Swift.Character> = [Avatar.ink, Avatar.blank]
        for avatar in AvatarCatalogue.all {
            XCTAssertEqual(avatar.height, Avatar.side, "\(avatar.id) has \(avatar.height) rows")
            XCTAssertEqual(avatar.width, Avatar.side, avatar.id)
            for (y, row) in avatar.rows.enumerated() {
                XCTAssertEqual(row.count, Avatar.side, "\(avatar.id)'s row \(y) is \(row.count) wide")
                XCTAssertTrue(Set(row).isSubset(of: allowed), "\(avatar.id)'s row \(y) is \(row)")
            }
            // Some ink, but not all ink.
            XCTAssertGreaterThan(avatar.pixels.count, 0, avatar.id)
            XCTAssertLessThan(avatar.pixels.count, Avatar.side * Avatar.side, avatar.id)
        }
    }

    func testIdsAndNamesAreUniqueAndEachIdIsItsNameInLowercase() {
        let ids = AvatarCatalogue.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        let names = AvatarCatalogue.all.map { $0.name.lowercased() }
        XCTAssertEqual(Set(names).count, names.count)
        for avatar in AvatarCatalogue.all {
            XCTAssertEqual(avatar.id, avatar.name.lowercased())
        }
        XCTAssertEqual(AvatarCatalogue.avatar("fang")?.name, "Fang")
        XCTAssertNil(AvatarCatalogue.avatar("Fang")) // ids are taken as they are
        XCTAssertNil(AvatarCatalogue.avatar("nobody"))
    }

    func testNoTwoAvatarsLookTheSame() {
        let grids = AvatarCatalogue.all.map(\.rows)
        XCTAssertEqual(Set(grids).count, grids.count)
    }

    func testProblemsAreFound() {
        let good = AvatarCatalogue.all[0]
        let problems = AvatarCatalogue.problems(in: [
            good,
            good,
            Avatar(id: "Big Bolt", name: "Big Bolt", kind: .robot, rows: good.rows),
            Avatar(id: "short", name: " ", kind: .robot, rows: Array(good.rows.dropLast())),
            Avatar(id: "smudged", name: "Smudged", kind: .monster, rows: [String(good.rows[0].dropLast()) + "x"] + good.rows.dropFirst()),
        ])
        XCTAssertEqual(problems, [
            "\"bolt\" is the id of two avatars.",
            "\"Big Bolt\" isn't an avatar's id: it has only lowercase letters, digits and hyphens.",
            "short has no name.",
            "short has 11 rows, not 12.",
            "smudged's row 0 has more than # and . in it.",
        ])
    }

    func testTheAgentsFilesCommentNamesEveryAvatar() throws {
        let shipped = try String(contentsOf: Cast.shippedFile, encoding: .utf8)
        let comment = shipped.components(separatedBy: "\n").filter { $0.hasPrefix("#") }.joined(separator: " ")
        for avatar in AvatarCatalogue.all {
            XCTAssertTrue(comment.range(of: "\\b\(avatar.id)\\b", options: .regularExpression) != nil, avatar.id)
        }
    }

    // MARK: The agents file

    func testTheAgentsFileGivesAnAvatarById() throws {
        let cast = try Cast.decode("""
            agents:
              - id: painter
                name: Painter
                avatar: " fang "
                role: You paint the house.
                helper: {name: brush, tools: [Read], description: Paints walls., prompt: You paint walls.}
              - id: plumber
                name: Plumber
                role: You fix the pipes.
                helper: {name: wrench, tools: [Read], description: Fixes pipes., prompt: You fix pipes.}
            """, from: "agents.yaml")
        XCTAssertEqual(cast.map(\.avatar), ["fang", nil])
    }

    // MARK: Kept across restarts

    func testAChoiceOutlastsARestartUntilTheAgentsFileChanges() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("avatars-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("avatars.json")

        let choices = AvatarChoices(file: file)
        await choices.choose("fang", for: "builder", fileAvatar: "bolt")
        let written = try String(contentsOf: file, encoding: .utf8)
        XCTAssertEqual(written, "{\n  \"builder\" : {\n    \"avatar\" : \"fang\",\n    \"file_avatar\" : \"bolt\"\n  }\n}")

        // After a restart, the Builder wears Fang again.
        var avatar = await AvatarChoices(file: file).avatar(for: "builder", fileAvatar: "bolt")
        XCTAssertEqual(avatar, "fang")
        // Someone else wears the agents file's.
        avatar = await AvatarChoices(file: file).avatar(for: "engineer", fileAvatar: "chip")
        XCTAssertEqual(avatar, "chip")

        // Until the agents file gives it another avatar: the newer word.
        let restarted = AvatarChoices(file: file)
        avatar = await restarted.avatar(for: "builder", fileAvatar: "tin")
        XCTAssertEqual(avatar, "tin")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        // Choosing the agents file's own, or going back to it, keeps nothing.
        await restarted.choose("tin", for: "builder", fileAvatar: "tin")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        await restarted.choose("boo", for: "builder", fileAvatar: "tin")
        await restarted.choose(nil, for: "builder", fileAvatar: "tin")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testAChosenAvatarTheServerNoLongerHasIsDropped() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("avatars-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("avatars.json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(#"{"builder":{"avatar":"long-gone"}}"#.utf8).write(to: file)

        let choices = AvatarChoices(file: file)
        let avatar = await choices.avatar(for: "builder", fileAvatar: nil)
        XCTAssertNil(avatar)
        let all = await choices.all
        XCTAssertTrue(all.isEmpty)
    }

    // MARK: The front ends

    @MainActor
    func testTheFrontEndsDrawTheAvatarsAndChooseOne() async throws {
        let cast = try Cast.decode("""
            agents:
              - id: painter
                name: Painter
                avatar: bolt
                role: You paint the house.
                helper: {name: brush, tools: [Read], description: Paints walls., prompt: You paint walls.}
              - id: plumber
                name: Plumber
                avatar: nobody
                role: You fix the pipes.
                helper: {name: wrench, tools: [Read], description: Fixes pipes., prompt: You fix pipes.}
            """, from: "agents.yaml")

        // Arguments of its own, rather than `.testing`'s, which some test
        // runners leave the test bundle in, for Vapor to take as a command.
        let app = try await Application.make(Environment(name: "testing", arguments: ["vapor"]))
        do {
            try await configure(app, players: .dummies(step: .milliseconds(20)), cast: cast)
            app.http.server.configuration.hostname = "127.0.0.1"
            app.http.server.configuration.port = 0 // any free port
            try await app.startup()
            let port = try XCTUnwrap(app.http.server.shared.localAddress?.port)
            let baseURL = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)"))
            let client = ALifeServerClient(baseURL: baseURL, urlSession: URLSession(configuration: .ephemeral))

            // Every avatar, as the server keeps it.
            let avatars = try await client.avatars()
            XCTAssertEqual(avatars, AvatarCatalogue.all)
            let (body, _) = try await URLSession(configuration: .ephemeral).data(for: URLRequest(url: baseURL.appendingPathComponent("/v1/avatars")))
            let first = try XCTUnwrap((try JSONSerialization.jsonObject(with: body) as? [[String: Any]])?.first)
            XCTAssertEqual(first["id"] as? String, "bolt")
            XCTAssertEqual(first["name"] as? String, "Bolt")
            XCTAssertEqual(first["kind"] as? String, "robot")
            XCTAssertEqual((first["rows"] as? [String])?.count, 12)

            // The agents file's, and one the server doesn't have is none.
            let server = ServerConnection(serverURLStore: InMemoryServerURLStore(baseURL), urlSession: URLSession(configuration: .ephemeral))
            server.connect()
            for _ in 0..<500 where server.phase != .live || server.avatars.isEmpty {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            XCTAssertEqual(server.avatars.count, 16)
            let painter = try XCTUnwrap(server.session("painter"))
            let plumber = try XCTUnwrap(server.session("plumber"))
            XCTAssertEqual(painter.avatar, "bolt")
            XCTAssertEqual(painter.fileAvatar, "bolt")
            XCTAssertNil(plumber.avatar)
            XCTAssertNil(plumber.fileAvatar)
            let summaries = try await client.agents()
            XCTAssertEqual(summaries.map(\.avatar), ["bolt", nil])

            // Choosing one puts it on the character for every front end.
            await painter.setAvatar("fang")
            XCTAssertNil(painter.lastError)
            var snapshot = try await client.state(of: "painter")
            XCTAssertEqual(snapshot.avatar, "fang")
            XCTAssertEqual(snapshot.fileAvatar, "bolt")
            await plumber.setAvatar("boo")
            snapshot = try await client.state(of: "plumber")
            XCTAssertEqual(snapshot.avatar, "boo")

            // Starting over keeps it.
            let conversation = painter.state.conversationID
            await painter.startOver()
            for _ in 0..<300 where painter.state.conversationID == conversation || painter.avatar != "fang" {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            snapshot = try await client.state(of: "painter")
            XCTAssertEqual(snapshot.avatar, "fang")

            // An id the server doesn't have is refused.
            var request = URLRequest(url: baseURL.appendingPathComponent("/v1/sessions/painter/avatar"))
            request.httpMethod = "PUT"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(#"{"avatar":"nobody"}"#.utf8)
            let (refusal, response) = try await URLSession(configuration: .ephemeral).data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 400)
            XCTAssertTrue(String(decoding: refusal, as: UTF8.self).contains("isn't one of the avatars a character can wear"), String(decoding: refusal, as: UTF8.self))
            snapshot = try await client.state(of: "painter")
            XCTAssertEqual(snapshot.avatar, "fang")

            // Back to the agents file's, or to none for one that gives none.
            await painter.setAvatar(nil)
            snapshot = try await client.state(of: "painter")
            XCTAssertEqual(snapshot.avatar, "bolt")
            await plumber.setAvatar(nil)
            snapshot = try await client.state(of: "plumber")
            XCTAssertNil(snapshot.avatar)
            server.disconnect()
        } catch {
            XCTFail("\(error)")
        }
        try await app.asyncShutdown()
    }
}

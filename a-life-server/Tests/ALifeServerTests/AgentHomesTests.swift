@testable import ALifeServer
import Foundation
import Vapor
import XCTest

/// The characters' homes: made with their sessions, left alone once they're
/// there but for a new name, which paths are in them, the homes nobody has,
/// and where they are.
final class AgentHomesTests: XCTestCase {
    private var folders: [URL] = []

    override func tearDown() {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders = []
    }

    /// An empty folder of its own, thrown away after the test.
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("homes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        folders.append(folder)
        return folder
    }

    private func read(_ file: URL) throws -> String {
        try String(contentsOf: file, encoding: .utf8)
    }

    private func write(_ text: String, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    /// `character` with another name, and the same id.
    private func renamed(_ character: Character, to name: String) -> Character {
        Character(
            id: character.id, name: name, color: character.color, avatar: character.avatar, changesThings: character.changesThings,
            permissionMode: character.permissionMode, model: character.model, workspace: character.workspace, about: character.about,
            role: character.role, helper: character.helper
        )
    }

    // MARK: The homes

    func testAHomeIsMadeWithHOMEmdAnEmptyIndexAndNotes() throws {
        let homes = AgentHomes(directory: try temporaryFolder().appendingPathComponent("a-life-homes", isDirectory: true))
        XCTAssertFalse(homes.hasHome(for: "builder"))

        let home = try homes.home(for: .builder)
        XCTAssertTrue(homes.hasHome(for: "builder"))
        XCTAssertEqual(home.id, "builder")
        XCTAssertEqual(home.root.lastPathComponent, "builder")
        XCTAssertEqual(home.root.deletingLastPathComponent().lastPathComponent, "a-life-homes")
        XCTAssertEqual(home.about.lastPathComponent, "HOME.md")
        XCTAssertEqual(home.index.path, home.root.appendingPathComponent("memory/MEMORY.md").path)

        let about = try read(home.about)
        let lines = about.components(separatedBy: "\n")
        XCTAssertEqual(Array(lines.prefix(4)), ["---", "id: builder", "name: Builder", "format: 1"])
        XCTAssertTrue(lines[4].hasPrefix("made: "), lines[4])
        XCTAssertEqual(lines[4].count, "made: 2026-12-24".count)
        XCTAssertEqual(lines[5], "---")
        XCTAssertTrue(about.contains("# The Builder's home"))

        XCTAssertEqual(try read(home.index), "")
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: home.notes.path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
    }

    func testANameYAMLWouldMisreadIsInQuotes() throws {
        let homes = AgentHomes(directory: try temporaryFolder())
        let home = try homes.home(for: .engineer)
        XCTAssertTrue(try read(home.about).contains("\nname: \"a*life Engineer\"\n"))
        XCTAssertEqual(AgentHomes.naming("---\nid: x\nname: Old\n---\n", "Say \"hi\""), "---\nid: x\nname: \"Say \\\"hi\\\"\"\n---\n")
    }

    func testMakingAHomeAgainChangesNothingButANewName() throws {
        let homes = AgentHomes(directory: try temporaryFolder())
        let home = try homes.home(for: .builder, today: Date(timeIntervalSince1970: 0))
        let memory = "---\nname: small\ndescription: Small buildings\ntype: feedback\nupdated: 2026-12-24\n---\nKeep them small.\n"
        try write(memory, to: home.memory.appendingPathComponent("small.md"))
        try write("- [Small](small.md): small buildings\n", to: home.index)
        try write("A checklist\n", to: home.notes.appendingPathComponent("checklist.md"))
        let about = try read(home.about) + "\nAnd a line of the person's own.\n"
        try write(about, to: home.about)

        // The same character, a day later: nothing changes.
        XCTAssertEqual(try homes.home(for: .builder, today: Date(timeIntervalSince1970: 86_400 * 400)), home)
        XCTAssertEqual(try read(home.about), about)
        XCTAssertEqual(try read(home.index), "- [Small](small.md): small buildings\n")
        XCTAssertEqual(try read(home.memory.appendingPathComponent("small.md")), memory)
        XCTAssertEqual(try read(home.notes.appendingPathComponent("checklist.md")), "A checklist\n")

        // Renamed: only the name in HOME.md changes.
        try homes.home(for: renamed(.builder, to: "Architect"))
        XCTAssertEqual(try read(home.about), about.replacingOccurrences(of: "\nname: Builder\n", with: "\nname: Architect\n"))
        XCTAssertEqual(try read(home.index), "- [Small](small.md): small buildings\n")
        XCTAssertEqual(try read(home.memory.appendingPathComponent("small.md")), memory)
    }

    func testWhatIsMissingFromAHomeIsMadeAgain() throws {
        let homes = AgentHomes(directory: try temporaryFolder())
        let home = try homes.home(for: .builder)
        try FileManager.default.removeItem(at: home.index)
        try FileManager.default.removeItem(at: home.notes)
        try FileManager.default.removeItem(at: home.about)
        try homes.home(for: .builder)
        XCTAssertEqual(try read(home.index), "")
        XCTAssertTrue(FileManager.default.fileExists(atPath: home.notes.path))
        XCTAssertTrue(try read(home.about).contains("\nid: builder\n"))
    }

    func testAHOMEmdWithoutFrontMatterIsLeftAlone() throws {
        let homes = AgentHomes(directory: try temporaryFolder())
        let home = try homes.home(for: .builder)
        try write("My own words\n", to: home.about)
        try homes.home(for: renamed(.builder, to: "Architect"))
        XCTAssertEqual(try read(home.about), "My own words\n")
    }

    func testANameLineMissingFromTheFrontMatterGoesAfterTheId() {
        XCTAssertEqual(AgentHomes.naming("---\nid: builder\nformat: 1\n---\nText\n", "Builder"), "---\nid: builder\nname: Builder\nformat: 1\n---\nText\n")
        XCTAssertNil(AgentHomes.naming("No front matter\n", "Builder"))
    }

    func testAnIdThatIsntAFolderOfItsOwnHasNoHome() throws {
        let folder = try temporaryFolder()
        let homes = AgentHomes(directory: folder.appendingPathComponent("homes", isDirectory: true))
        for id in ["", ".", "..", ".departed", "../lot", "a/b"] {
            XCTAssertThrowsError(try homes.home(for: Character(
                id: id, name: "Stray", color: nil, changesThings: false, permissionMode: "default", model: nil, workspace: .lot,
                role: "A stray.", helper: Character.builder.helper
            )), id)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("lot").path))
    }

    func testTheUnclaimedHomesAreThoseNoCharacterInTheCastHas() throws {
        let folder = try temporaryFolder()
        let homes = AgentHomes(directory: folder)
        XCTAssertEqual(AgentHomes(directory: folder.appendingPathComponent("nowhere")).unclaimed(by: shippedCast), [])
        for character in shippedCast {
            try homes.home(for: character)
        }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("painter"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("old-engineer"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent(".departed/gone"), withIntermediateDirectories: true)
        try write("not a home", to: folder.appendingPathComponent("notes.txt"))

        XCTAssertEqual(homes.unclaimed(by: shippedCast), ["old-engineer", "painter"])
        XCTAssertEqual(homes.unclaimed(by: [.builder]), ["conservationist", "engineer", "old-engineer", "painter", "team-lead"])
    }

    // MARK: Inside or not

    func testOnlyPathsInTheHomeAreAllowedWithoutAsking() throws {
        let folder = try temporaryFolder()
        let homes = AgentHomes(directory: folder.appendingPathComponent("homes", isDirectory: true))
        let home = try homes.home(for: .builder)
        let lot = folder.appendingPathComponent("lot", isDirectory: true)
        try FileManager.default.createDirectory(at: lot, withIntermediateDirectories: true)
        let root = home.root.path

        XCTAssertTrue(home.allowsWithoutAsking(path: root))
        XCTAssertTrue(home.allowsWithoutAsking(path: home.index.path))
        XCTAssertTrue(home.allowsWithoutAsking(path: home.memory.appendingPathComponent("new-memory.md").path))
        XCTAssertTrue(home.allowsWithoutAsking(path: home.notes.appendingPathComponent("drafts/plan.md").path))
        XCTAssertTrue(home.allowsWithoutAsking(path: root + "/./notes//log.md"))
        XCTAssertTrue(home.allowsWithoutAsking(path: root + "/notes/../memory/MEMORY.md"))

        XCTAssertFalse(home.allowsWithoutAsking(path: homes.directory.path))
        XCTAssertFalse(home.allowsWithoutAsking(path: homes.directory.appendingPathComponent("HOME.md").path))
        XCTAssertFalse(home.allowsWithoutAsking(path: homes.folder(for: "engineer").appendingPathComponent("memory/MEMORY.md").path))
        XCTAssertFalse(home.allowsWithoutAsking(path: root + "/../lot/x"))
        XCTAssertFalse(home.allowsWithoutAsking(path: root + "/../../lot/buildings/shed.md"))
        XCTAssertFalse(home.allowsWithoutAsking(path: root + "-2/memory/MEMORY.md"))
        XCTAssertFalse(home.allowsWithoutAsking(path: lot.appendingPathComponent("buildings/shed.md").path))
        XCTAssertFalse(home.allowsWithoutAsking(path: "/etc/passwd"))
    }

    func testALinkInTheHomeThatLeadsOutOfItIsntInIt() throws {
        let folder = try temporaryFolder()
        let home = try AgentHomes(directory: folder.appendingPathComponent("homes", isDirectory: true)).home(for: .builder)
        let lot = folder.appendingPathComponent("lot", isDirectory: true)
        try FileManager.default.createDirectory(at: lot, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: home.notes.appendingPathComponent("lot").path, withDestinationPath: lot.path)
        try FileManager.default.createSymbolicLink(atPath: home.notes.appendingPathComponent("up").path, withDestinationPath: "../..")
        try FileManager.default.createSymbolicLink(atPath: home.notes.appendingPathComponent("memories").path, withDestinationPath: "../memory")

        XCTAssertFalse(home.allowsWithoutAsking(path: home.notes.appendingPathComponent("lot/buildings/shed.md").path))
        XCTAssertFalse(home.allowsWithoutAsking(path: home.notes.appendingPathComponent("up/lot/x").path))
        XCTAssertFalse(home.allowsWithoutAsking(path: home.notes.appendingPathComponent("up/engineer/memory/MEMORY.md").path))
        // A link that stays in the home, or leads back into it, is still in it.
        XCTAssertTrue(home.allowsWithoutAsking(path: home.notes.appendingPathComponent("up/builder/notes/x.md").path))
        XCTAssertTrue(home.allowsWithoutAsking(path: home.notes.appendingPathComponent("memories/MEMORY.md").path))
    }

    func testARelativePathIsTakenFromItsDirectory() throws {
        let folder = try temporaryFolder()
        let homes = AgentHomes(directory: folder.appendingPathComponent("homes", isDirectory: true))
        let home = try homes.home(for: .builder)
        XCTAssertFalse(home.allowsWithoutAsking(path: "memory/MEMORY.md"))
        XCTAssertTrue(home.allowsWithoutAsking(path: "memory/MEMORY.md", from: home.root))
        XCTAssertTrue(home.allowsWithoutAsking(path: "builder/notes/x.md", from: homes.directory))
        XCTAssertFalse(home.allowsWithoutAsking(path: "engineer/notes/x.md", from: homes.directory))
        XCTAssertFalse(home.allowsWithoutAsking(path: "../lot/x", from: home.root))
    }

    func testALinkThatGoesRoundInCirclesLeadsNowhere() throws {
        let folder = try temporaryFolder()
        let home = try AgentHomes(directory: folder).home(for: .builder)
        let loop = home.notes.appendingPathComponent("loop").path
        try FileManager.default.createSymbolicLink(atPath: loop, withDestinationPath: loop)
        XCTAssertNil(AgentHome.resolved(loop + "/x"))
        XCTAssertFalse(home.allowsWithoutAsking(path: loop + "/x"))
    }

    // MARK: The setting

    func testTheHomesAreInALIFE_HOMES_DIR() {
        XCTAssertEqual(
            AgentHomes.directory(in: [:]).path,
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("a-life-homes").path
        )
        XCTAssertEqual(AgentHomes.directory(in: ["ALIFE_HOMES_DIR": ""]).lastPathComponent, "a-life-homes")
        XCTAssertEqual(AgentHomes.directory(in: ["ALIFE_HOMES_DIR": "/srv/homes"]).path, "/srv/homes")
        XCTAssertEqual(
            AgentHomes.directory(in: ["ALIFE_HOMES_DIR": "~/elsewhere"]).path,
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("elsewhere").path
        )
    }

    // MARK: The server

    func testTheServerMakesAHomeForEachCharacterAndLeavesTheOthers() async throws {
        let folder = try temporaryFolder()
        let painter = folder.appendingPathComponent("painter/notes/palette.md")
        try write("Ochre\n", to: painter)

        let app = try await Application.make(Environment(name: "testing", arguments: ["vapor"]))
        try await configure(app, players: .dummies(step: .milliseconds(20)), cast: [.birdwatcher, .builder], homesDirectory: folder)
        let homes = AgentHomes(directory: folder)
        XCTAssertTrue(homes.hasHome(for: "birdwatcher"))
        XCTAssertTrue(homes.hasHome(for: "builder"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("builder/HOME.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("builder/memory/MEMORY.md").path))
        XCTAssertEqual(try read(painter), "Ochre\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("painter/HOME.md").path))
        XCTAssertEqual(homes.unclaimed(by: [.birdwatcher, .builder]), ["painter"])
        try await app.asyncShutdown()
    }
}

@testable import ALifeServer
import Foundation
import Vapor
import XCTest

/// Bringing the memories Claude Code kept for the characters into their
/// homes, from a made-up `CLAUDE_CONFIG_DIR`: whose folder is whose, the
/// front matter made plain, shared folders, homes that have memories
/// already, folders nobody works in, and the `import-memories` command.
final class ClaudeMemoryImportTests: XCTestCase {
    private var folders: [URL] = []

    override func tearDown() {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders = []
    }

    /// An empty folder of its own, thrown away after the test.
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("memories-\(UUID().uuidString)", isDirectory: true)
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

    /// Everything under `folder`, by its path there, with what is in each file.
    private func snapshot(_ folder: URL) throws -> [String: String] {
        var files: [String: String] = [:]
        let enumerator = FileManager.default.enumerator(atPath: folder.path)
        while let path = enumerator?.nextObject() as? String {
            let url = folder.appendingPathComponent(path)
            var isDirectory: ObjCBool = false
            _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            files[path] = isDirectory.boolValue ? "(folder)" : try read(url)
        }
        return files
    }

    /// A lot, an a*life checkout, a projects folder, the homes and Claude
    /// Code's folder, all in a temporary folder.
    private struct Places {
        let lot: URL
        let checkout: URL
        let projects: URL
        let homes: AgentHomes
        let claude: URL
        let importer: ClaudeMemoryImport

        /// Claude Code's memory folder for `directory`.
        func memory(of directory: URL) -> URL {
            importer.folder(for: ClaudeCode.slug(of: directory.path))
        }
    }

    private func makePlaces() throws -> Places {
        let folder = try temporaryFolder()
        let places = Places(
            lot: folder.appendingPathComponent("a-life-lot", isDirectory: true),
            checkout: folder.appendingPathComponent("a-life", isDirectory: true),
            projects: folder.appendingPathComponent("a-life-projects", isDirectory: true),
            homes: AgentHomes(directory: folder.appendingPathComponent("a-life-homes", isDirectory: true)),
            claude: folder.appendingPathComponent(".claude", isDirectory: true),
            importer: ClaudeMemoryImport(
                configDirectory: folder.appendingPathComponent(".claude", isDirectory: true),
                lot: folder.appendingPathComponent("a-life-lot", isDirectory: true),
                repository: folder.appendingPathComponent("a-life", isDirectory: true),
                projects: folder.appendingPathComponent("a-life-projects", isDirectory: true)
            )
        )
        for directory in [places.lot, places.checkout, places.projects] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return places
    }

    /// A memory as Claude Code writes it.
    private let claudeMemory = """
        ---
        name: no-builds-or-tests
        description: "Never run tests or compile anything on this machine; hardware is too weak"
        metadata:
          node_type: memory
          type: feedback
          originSessionId: 1b11de00-900d-48a4-9c45-e6c8fefdcfb0
          modified: 2026-11-30T18:09:21.707Z
        ---

        Never run tests or compile anything here.

        **Why:** The person said this machine runs on weak hardware.

        """

    /// The same memory, made plain.
    private let plainMemory = """
        ---
        name: no-builds-or-tests
        description: "Never run tests or compile anything on this machine; hardware is too weak"
        type: feedback
        updated: 2026-11-30
        ---

        Never run tests or compile anything here.

        **Why:** The person said this machine runs on weak hardware.

        """

    private let claudeIndex = "- [No builds or tests](no-builds-or-tests.md) — never compile or run tests here\n"

    /// A character who works on a project of its own, cloned from a repository.
    private let painter = Character(
        id: "painter", name: "Painter", color: "#AA3377", changesThings: true, permissionMode: "default", model: nil,
        workspace: .project(Project(id: "painter", source: .repository("git@github.com:you/paint.git", branch: nil))),
        role: "You are the Painter.", helper: Character.builder.helper
    )

    // MARK: Whose folder is whose

    func testTheSlugIsThePathWithEverythingButLettersAndDigitsADash() {
        XCTAssertEqual(ClaudeCode.slug(of: "/home/alife/a-life-lot"), "-home-alife-a-life-lot")
        XCTAssertEqual(ClaudeCode.slug(of: "/home/alife/a-life"), "-home-alife-a-life")
        XCTAssertEqual(ClaudeCode.slug(of: "/Users/me/My Project_2.0"), "-Users-me-My-Project-2-0")
        XCTAssertEqual(ClaudeCode.slug(of: "/srv/café"), "-srv-caf-")
        XCTAssertEqual(ClaudeCode.slug(of: "/srv/🐑"), "-srv---")
    }

    func testEachCharacterWorksWhereClaudeCodeIsStarted() throws {
        let places = try makePlaces()
        let directory = { (character: Character) in
            ClaudeCode.workingDirectory(for: character.workspace, lot: places.lot, repository: places.checkout, projects: places.projects)
        }
        XCTAssertEqual(directory(.builder), places.lot)
        XCTAssertEqual(directory(.engineer), places.checkout)
        XCTAssertEqual(directory(painter), places.projects.appendingPathComponent("painter", isDirectory: true))
        XCTAssertNil(ClaudeCode.workingDirectory(for: .aLife, lot: places.lot, repository: nil, projects: places.projects))
        let mine = URL(fileURLWithPath: "/srv/mine", isDirectory: true)
        XCTAssertEqual(ClaudeCode.workingDirectory(for: .project(Project(id: "x", source: .directory(mine))), lot: places.lot, repository: nil, projects: places.projects), mine)

        XCTAssertEqual(places.importer.slugs(of: .builder).first, ClaudeCode.slug(of: places.lot.path))
        XCTAssertEqual(
            places.importer.folder(for: "-home-alife-a-life-lot").path,
            places.claude.appendingPathComponent("projects/-home-alife-a-life-lot/memory").path
        )
    }

    func testClaudeCodesFolderIsCLAUDE_CONFIG_DIR() {
        XCTAssertEqual(ClaudeMemoryImport.configDirectory(in: ["CLAUDE_CONFIG_DIR": "/home/alife/.claude"]).path, "/home/alife/.claude")
        XCTAssertEqual(
            ClaudeMemoryImport.configDirectory(in: [:]).path,
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude").path
        )
    }

    // MARK: Made plain

    func testAMemorysFrontMatterIsMadePlain() {
        XCTAssertEqual(ClaudeMemoryImport.plain(claudeMemory, modified: nil), plainMemory)
        // One that says nothing of when gets the day its file was changed.
        let undated = "---\nname: x\ndescription: X\nmetadata:\n  type: user\n---\nBody\n"
        let day = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15, wherever the server is
        XCTAssertTrue(ClaudeMemoryImport.plain(undated, modified: day).hasPrefix("---\nname: x\ndescription: X\ntype: user\nupdated: 2027-01-1"))
        // One that is plain already stays as it is, and one without front matter too.
        XCTAssertEqual(ClaudeMemoryImport.plain(plainMemory, modified: nil), plainMemory)
        XCTAssertEqual(ClaudeMemoryImport.plain("Just a note\n", modified: day), "Just a note\n")
        XCTAssertEqual(ClaudeMemoryImport.day(of: "\"2026-12-23T20:51:24.529Z\""), "2026-12-23")
        XCTAssertEqual(ClaudeMemoryImport.day(of: "yesterday"), "yesterday")
    }

    // MARK: Bringing them over

    func testACharactersOwnFolderIsCopiedWithItsFrontMatterMadePlain() throws {
        let places = try makePlaces()
        let folder = places.memory(of: places.checkout)
        try write(claudeMemory, to: folder.appendingPathComponent("no-builds-or-tests.md"))
        try write(claudeIndex, to: folder.appendingPathComponent("MEMORY.md"))
        let cast: [Character] = [.builder, .engineer]

        let memories = try XCTUnwrap(places.importer.memories(of: .engineer, among: cast))
        XCTAssertEqual(memories.sharedWith, [])
        XCTAssertEqual(memories.count, 1)
        XCTAssertEqual(memories.folder, folder)

        let home = try places.homes.home(for: .engineer)
        let about = try read(home.about)
        XCTAssertEqual(try places.importer.bringOverIfAny(for: .engineer, among: cast, into: home), memories)
        XCTAssertEqual(try read(home.memory.appendingPathComponent("no-builds-or-tests.md")), plainMemory)
        XCTAssertEqual(try read(home.index), claudeIndex)
        XCTAssertEqual(home.broughtOver, ["claude-code:\(ClaudeCode.slug(of: places.checkout.path))"])
        // HOME.md only gains the line saying so, at the end of its front matter.
        XCTAssertEqual(
            try read(home.about),
            about.replacingOccurrences(of: "\n---\n#", with: "\nbrought_over: [\"claude-code:\(ClaudeCode.slug(of: places.checkout.path))\"]\n---\n#")
        )
        XCTAssertFalse(home.hasNoMemoriesYet)
    }

    func testASharedFolderGoesToEachCharacterSharingItUnderAHeadingNamingTheOthers() throws {
        let places = try makePlaces()
        let folder = places.memory(of: places.lot)
        try write(claudeMemory, to: folder.appendingPathComponent("no-builds-or-tests.md"))
        try write(claudeIndex, to: folder.appendingPathComponent("MEMORY.md"))
        let cast = shippedCast // the Builder, the Team Lead and the Conservationist work on the lot

        for character in [Character.builder, .teamLead, .conservationist] {
            let home = try places.homes.home(for: character)
            XCTAssertNotNil(try places.importer.bringOverIfAny(for: character, among: cast, into: home), character.name)
            XCTAssertEqual(try read(home.memory.appendingPathComponent("no-builds-or-tests.md")), plainMemory, character.name)
        }
        let builder = try read(places.homes.folder(for: "builder").appendingPathComponent("memory/MEMORY.md"))
        XCTAssertEqual(
            builder,
            "## Brought over from the memory you shared with the Team Lead and the Conservationist\n\nDelete the ones that aren't yours.\n\n" + claudeIndex
        )
        let teamLead = try read(places.homes.folder(for: "team-lead").appendingPathComponent("memory/MEMORY.md"))
        XCTAssertTrue(teamLead.hasPrefix("## Brought over from the memory you shared with the Builder and the Conservationist\n"), teamLead)
        // The Engineer works elsewhere, and gets none of it.
        let engineer = try places.homes.home(for: .engineer)
        XCTAssertNil(try places.importer.bringOverIfAny(for: .engineer, among: cast, into: engineer))
        XCTAssertEqual(try read(engineer.index), "")
        XCTAssertEqual(engineer.broughtOver, [])
    }

    func testAHomeWithMemoriesAlreadyGetsNothing() throws {
        let places = try makePlaces()
        let folder = places.memory(of: places.lot)
        try write(claudeMemory, to: folder.appendingPathComponent("no-builds-or-tests.md"))
        try write(claudeIndex, to: folder.appendingPathComponent("MEMORY.md"))

        // One with a memory of its own.
        let home = try places.homes.home(for: .builder)
        try write("- [Small](small.md): small buildings\n", to: home.index)
        try write("---\nname: small\n---\nSmall.\n", to: home.memory.appendingPathComponent("small.md"))
        XCTAssertNil(try places.importer.bringOverIfAny(for: .builder, among: shippedCast, into: home))
        XCTAssertEqual(try read(home.index), "- [Small](small.md): small buildings\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.memory.appendingPathComponent("no-builds-or-tests.md").path))

        // One that had them brought over once, and has deleted them since:
        // they don't come back.
        let teamLead = try places.homes.home(for: .teamLead)
        try places.importer.bringOverIfAny(for: .teamLead, among: shippedCast, into: teamLead)
        try FileManager.default.removeItem(at: teamLead.memory.appendingPathComponent("no-builds-or-tests.md"))
        try write("", to: teamLead.index)
        XCTAssertNil(try places.importer.bringOverIfAny(for: .teamLead, among: shippedCast, into: teamLead))
        XCTAssertFalse(FileManager.default.fileExists(atPath: teamLead.memory.appendingPathComponent("no-builds-or-tests.md").path))

        // One made before memories were brought over, with nothing in it
        // yet, has none, so it gets them.
        let conservationist = try places.homes.home(for: .conservationist)
        XCTAssertTrue(conservationist.hasNoMemoriesYet)
        XCTAssertNotNil(try places.importer.bringOverIfAny(for: .conservationist, among: shippedCast, into: conservationist))
    }

    func testFoldersNobodyWorksInAreLeftAndReported() throws {
        let places = try makePlaces()
        let gone = places.importer.folder(for: "-home-alife-a-life-projects-plumber")
        let mine = places.importer.folder(for: "-Users-me-Code-mine")
        let empty = places.importer.folder(for: "-home-alife-somewhere-empty")
        try write(claudeIndex, to: gone.appendingPathComponent("MEMORY.md"))
        try write(claudeMemory, to: mine.appendingPathComponent("no-builds-or-tests.md"))
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        try write(claudeIndex, to: places.memory(of: places.lot).appendingPathComponent("MEMORY.md"))
        let before = try snapshot(places.claude)

        XCTAssertEqual(places.importer.unclaimedFolders(by: shippedCast + [painter]), [mine, gone])
        for character in shippedCast {
            try places.importer.bringOverIfAny(for: character, among: shippedCast, into: try places.homes.home(for: character))
        }
        XCTAssertEqual(try snapshot(places.claude), before)
    }

    func testAProjectsCloneHasAFolderOfItsOwn() throws {
        let places = try makePlaces()
        let clone = places.projects.appendingPathComponent("painter", isDirectory: true)
        try write(claudeMemory, to: places.memory(of: clone).appendingPathComponent("no-builds-or-tests.md"))
        let memories = try XCTUnwrap(places.importer.memories(of: painter, among: shippedCast + [painter]))
        XCTAssertEqual(memories.sharedWith, [])
        XCTAssertEqual(memories.source, "claude-code:\(ClaudeCode.slug(of: clone.path))")
        XCTAssertNil(places.importer.memories(of: .builder, among: shippedCast + [painter]))
    }

    func testNothingInClaudeCodesFolderIsChangedOrDeleted() throws {
        let places = try makePlaces()
        let folder = places.memory(of: places.lot)
        try write(claudeMemory, to: folder.appendingPathComponent("no-builds-or-tests.md"))
        try write(claudeIndex, to: folder.appendingPathComponent("MEMORY.md"))
        try write("{}", to: places.claude.appendingPathComponent("projects/-x/session.jsonl"))
        let before = try snapshot(places.claude)
        for character in shippedCast {
            try places.importer.bringOverIfAny(for: character, among: shippedCast, into: try places.homes.home(for: character))
        }
        XCTAssertEqual(try snapshot(places.claude), before)
    }

    func testHOMEmdSaysWhatWasBroughtOver() throws {
        let text = "---\nid: builder\nname: Builder\nformat: 1\n---\n# The Builder's home\n"
        let once = try XCTUnwrap(AgentHome.recording("claude-code:-a", broughtOverIn: text))
        XCTAssertEqual(once, "---\nid: builder\nname: Builder\nformat: 1\nbrought_over: [\"claude-code:-a\"]\n---\n# The Builder's home\n")
        XCTAssertEqual(AgentHome.broughtOver(in: once), ["claude-code:-a"])
        let twice = try XCTUnwrap(AgentHome.recording("claude-code:-b", broughtOverIn: once))
        XCTAssertEqual(AgentHome.broughtOver(in: twice), ["claude-code:-a", "claude-code:-b"])
        XCTAssertEqual(AgentHome.recording("claude-code:-b", broughtOverIn: twice), twice)
        // As the plan writes it, without quotes, too.
        XCTAssertEqual(AgentHome.broughtOver(in: "---\nbrought_over: [claude-code:-home-alife-a-life-lot]\n---\n"), ["claude-code:-home-alife-a-life-lot"])
        XCTAssertNil(AgentHome.recording("claude-code:-a", broughtOverIn: "No front matter\n"))
    }

    // MARK: The command

    /// The environment of the command, for `places`, with no agents of the
    /// person's own or added ones, so the cast is the built-in agents.
    private func environment(_ places: Places) -> [String: String] {
        [
            "ALIFE_AGENTS_FILE": places.lot.appendingPathComponent("none.yaml").path,
            "ALIFE_ADDED_AGENTS_FILE": places.lot.appendingPathComponent("none-added.yaml").path,
            "ALIFE_AGENT_OVERRIDES_FILE": places.lot.appendingPathComponent("no-overrides.yaml").path,
            "ALIFE_LOT_DIR": places.lot.path,
            "ALIFE_REPO_DIR": places.checkout.path,
            "ALIFE_PROJECTS_DIR": places.projects.path,
            "ALIFE_HOMES_DIR": places.homes.directory.path,
            "CLAUDE_CONFIG_DIR": places.claude.path,
        ]
    }

    func testWithoutConfirmedTheCommandOnlySaysWhatItWouldBringOver() throws {
        let places = try makePlaces()
        try write(claudeMemory, to: places.memory(of: places.lot).appendingPathComponent("no-builds-or-tests.md"))
        try write(claudeIndex, to: places.memory(of: places.lot).appendingPathComponent("MEMORY.md"))
        try write(claudeIndex, to: places.importer.folder(for: "-home-alife-a-life-projects-plumber").appendingPathComponent("MEMORY.md"))
        let before = try snapshot(places.claude)

        let (succeeded, said) = ImportMemories.run(confirmed: false, environment: environment(places))
        XCTAssertTrue(succeeded, said)
        XCTAssertTrue(said.contains("The Builder (builder): would bring the Builder's 1 memory from \(places.memory(of: places.lot).path) (shared with the Team Lead and the Conservationist) over into \(places.homes.folder(for: "builder").path)."), said)
        XCTAssertTrue(said.contains("The a*life Engineer (engineer) has no memories from Claude Code"), said)
        XCTAssertTrue(said.contains("-home-alife-a-life-projects-plumber"), said)
        XCTAssertTrue(said.contains("Nothing was changed."), said)
        XCTAssertFalse(FileManager.default.fileExists(atPath: places.homes.directory.path))
        XCTAssertEqual(try snapshot(places.claude), before)
    }

    func testWithConfirmedTheCommandBringsThemOverIntoTheHomesThatHaveNoneYet() throws {
        let places = try makePlaces()
        try write(claudeMemory, to: places.memory(of: places.lot).appendingPathComponent("no-builds-or-tests.md"))
        try write(claudeIndex, to: places.memory(of: places.lot).appendingPathComponent("MEMORY.md"))
        // The Builder's home was made by a server that didn't bring
        // memories over, and has none; the Team Lead's has one of its own.
        try places.homes.home(for: .builder)
        let teamLead = try places.homes.home(for: .teamLead)
        try write("- [Mine](mine.md): mine\n", to: teamLead.index)
        let before = try snapshot(places.claude)

        let (succeeded, said) = ImportMemories.run(confirmed: true, environment: environment(places))
        XCTAssertTrue(succeeded, said)
        let builder = AgentHome(id: "builder", root: places.homes.folder(for: "builder"))
        XCTAssertEqual(try read(builder.memory.appendingPathComponent("no-builds-or-tests.md")), plainMemory)
        XCTAssertEqual(builder.broughtOver.count, 1)
        let conservationist = AgentHome(id: "conservationist", root: places.homes.folder(for: "conservationist"))
        XCTAssertEqual(try read(conservationist.memory.appendingPathComponent("no-builds-or-tests.md")), plainMemory)
        XCTAssertEqual(try read(teamLead.index), "- [Mine](mine.md): mine\n")
        XCTAssertTrue(said.contains("The Team Lead (team-lead) has memories in its home already"), said)
        XCTAssertEqual(try snapshot(places.claude), before)

        // Run again, it brings nothing over.
        try FileManager.default.removeItem(at: builder.memory.appendingPathComponent("no-builds-or-tests.md"))
        XCTAssertTrue(ImportMemories.run(confirmed: true, environment: environment(places)).succeeded)
        XCTAssertFalse(FileManager.default.fileExists(atPath: builder.memory.appendingPathComponent("no-builds-or-tests.md").path))
    }

    func testTheCommandTakesNothingButConfirmed() {
        XCTAssertEqual(ImportMemories.main(["--yes"]), 1)
    }

    // MARK: The server

    func testTheServerBringsThemOverIntoTheHomesItMakesAndOnlyThose() async throws {
        let places = try makePlaces()
        try write(claudeMemory, to: places.memory(of: places.lot).appendingPathComponent("no-builds-or-tests.md"))
        try write(claudeIndex, to: places.memory(of: places.lot).appendingPathComponent("MEMORY.md"))
        // The Team Lead's home is there from before, with nothing in it.
        try places.homes.home(for: .teamLead)

        let app = try await Application.make(Environment(name: "testing", arguments: ["vapor"]))
        try await configure(
            app, players: .dummies(step: .milliseconds(20)), cast: [.builder, .teamLead],
            homesDirectory: places.homes.directory, claudeMemories: places.importer
        )
        let builder = AgentHome(id: "builder", root: places.homes.folder(for: "builder"))
        XCTAssertEqual(try read(builder.memory.appendingPathComponent("no-builds-or-tests.md")), plainMemory)
        XCTAssertTrue(try read(builder.index).hasPrefix("## Brought over from the memory you shared with the Team Lead\n"))
        let teamLead = AgentHome(id: "team-lead", root: places.homes.folder(for: "team-lead"))
        XCTAssertEqual(try read(teamLead.index), "")
        XCTAssertEqual(teamLead.broughtOver, [])
        try await app.asyncShutdown()
    }
}

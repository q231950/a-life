import ALifeAPI
@testable import ALifeServer
import XCTest

/// Changing any agent: the overrides the server lays over the built-in
/// agents and the person's own, the Team Lead's show-agent, edit-agent and
/// reset-agent, and an added agent changed where it is. The built-in agents
/// and the agents file are never written.
final class AgentOverridesTests: XCTestCase {
    /// One agent of the person's own, with every field.
    private let painter = """
        agents:
          - id: painter
            name: Painter
            color: "#3366CC"
            avatar: fang
            permission_mode: acceptEdits
            model: opus
            works_in: a-life
            changes_things: true
            about: Paints the houses on the lot
            role: |
              You are the Painter.

              You paint the house.
            helper:
              name: brush
              tools: [Read, Edit]
              model: haiku
              description: Paints walls.
              prompt: |
                You paint walls.
        """

    /// The fields of a new agent, the plumber, as the recruiter gives them.
    private let plumber = """
        id: plumber
        name: Plumber
        color: "#2266AA"
        model: sonnet
        role: |
          You are the Plumber.

          You fix the pipes.
        helper:
          name: wrench
          tools: [Read, Edit]
          description: Fixes pipes.
          prompt: |
            You fix pipes.
        """

    /// The files of a test, none there until it writes them.
    private struct Files {
        let agentsFile: URL
        let addedFile: URL
        let overridesFile: URL
        let environment: [String: String]

        /// Each file's text, or `nil` if it isn't there.
        var texts: [String?] {
            [agentsFile, addedFile, overridesFile, Cast.builtInFile, Cast.shippedFile].map { (file: URL) -> String? in
                try? String(contentsOf: file, encoding: .utf8)
            }
        }
    }

    /// A directory that is gone when the test ends, with the environment that
    /// points the server at an agents file, an added agents file and an
    /// overrides file in it.
    private func makeFiles(agents: String? = nil, overrides: String? = nil) throws -> Files {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let agentsFile = directory.appendingPathComponent("agents.yaml")
        let addedFile = directory.appendingPathComponent("state/added-agents.yaml")
        let overridesFile = directory.appendingPathComponent("state/agent-overrides.yaml")
        if let agents { try agents.write(to: agentsFile, atomically: true, encoding: .utf8) }
        if let overrides {
            try FileManager.default.createDirectory(at: overridesFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try overrides.write(to: overridesFile, atomically: true, encoding: .utf8)
        }
        return Files(
            agentsFile: agentsFile, addedFile: addedFile, overridesFile: overridesFile,
            environment: [
                "ALIFE_AGENTS_FILE": agentsFile.path, "ALIFE_ADDED_AGENTS_FILE": addedFile.path,
                "ALIFE_AGENT_OVERRIDES_FILE": overridesFile.path,
            ]
        )
    }

    // MARK: Fields

    func testEveryAgentReadsBackJustAsItIsFromItsFields() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let projects = [
            "project:\n      path: \(directory.path)",
            "project:\n      repo: git@github.com:you/app.git\n      branch: release/2.0",
            "project:\n      repos:\n        - repo: git@github.com:you/app.git\n          branch: main\n        - repo: git@github.com:you/server.git",
        ]
        let texts = [painter] + projects.map { painter.replacingOccurrences(of: "works_in: a-life", with: $0) }
        let painters = try texts.map { try Cast.decode($0, from: "agents.yaml")[0] }
        // Roles with blank lines, quotes, colons, # and backticks, names
        // with a *, colours that start with a #, and tools with brackets.
        let everyone: [Character] = Cast.builtIn + painters + [Character.birdwatcher]
        for character in everyone {
            let fields = AgentFields(character)
            XCTAssertEqual(try Cast.decodeAgent(fields.yaml, from: character.id), character, character.id)
        }
        XCTAssertEqual(AgentFields(Character.engineer).worksIn, "a-life")
        XCTAssertEqual(YAMLText.scalar("Bash(git status:*)"), "\"Bash(git status:*)\"")
        XCTAssertEqual(YAMLText.scalar("yes"), "\"yes\"")
        XCTAssertEqual(YAMLText.scalar("Read"), "Read")
        XCTAssertEqual(YAMLText.lines("role", "One.\n\nTwo: three."), ["role: |-", "  One.", "", "  Two: three."])
        XCTAssertEqual(YAMLText.lines("role", "  Indented.\nNot."), ["role: \"  Indented.\\nNot.\""])
    }

    func testChangesAreLaidOverAnAgentFieldByFieldAndWhereItWorksAsAWhole() {
        let base = AgentFields(Character.builder)
        let changes = AgentFields(model: "opus", project: ProjectFields(repo: "git@github.com:you/app.git"), helper: HelperFields(tools: ["Read"]))
        let laid = changes.laid(over: base)
        XCTAssertEqual(laid.model, "opus")
        XCTAssertNil(laid.worksIn)
        XCTAssertEqual(laid.project, ProjectFields(repo: "git@github.com:you/app.git"))
        XCTAssertEqual(laid.helper?.tools, ["Read"])
        XCTAssertEqual(laid.helper?.prompt, Character.builder.helper.prompt)
        XCTAssertEqual(laid.role, Character.builder.role)
        // Only what differs is a change.
        XCTAssertEqual(laid.changes(from: base), changes)
        XCTAssertEqual(base.changes(from: base), AgentFields())
        XCTAssertEqual(changes.fieldNames, ["model", "project", "helper.tools"])
        XCTAssertEqual(try changes.without("works_in").without("helper.tools"), AgentFields(model: "opus"))
        XCTAssertThrowsError(try changes.without("colour"))
    }

    // MARK: The overrides file

    func testOverridesAreLaidOverTheBuiltInAgentsAndThePersonsOwn() throws {
        let files = try makeFiles(agents: painter, overrides: """
            overrides:
              builder:
                model: opus
                helper:
                  tools: [Read, Write]
              painter:
                name: Decorator
                works_in: lot
            """)
        let before = files.texts
        var warnings: [String] = []
        let layers = try Cast.layers(in: files.environment, warn: { warnings.append($0) })
        XCTAssertEqual(warnings, [])
        XCTAssertEqual(layers.all.map(\.id), ["builder", "engineer", "team-lead", "conservationist", "painter"])

        let builder = try XCTUnwrap(layers.agent("builder")?.character)
        XCTAssertEqual(builder.model, .opus)
        XCTAssertEqual(builder.helper.tools, ["Read", "Write"])
        // Everything not overridden is the server's, as it updates.
        XCTAssertEqual(builder.role, Character.builder.role)
        XCTAssertEqual(builder.helper.prompt, Character.builder.helper.prompt)
        XCTAssertEqual(builder.color, Character.builder.color)

        let decorator = try XCTUnwrap(layers.agent("Decorator"))
        XCTAssertEqual(decorator.origin, Cast.Origin.agentsFile)
        XCTAssertEqual(decorator.character.id, "painter")
        XCTAssertEqual(decorator.character.workspace, .lot)
        XCTAssertEqual(decorator.character.helper.tools, ["Read", "Edit"])

        // What they were is kept, for the team to lay changes over again.
        XCTAssertEqual(Set(layers.originals.keys), ["builder", "painter"])
        XCTAssertEqual(layers.originalBuiltIn, Cast.builtIn)
        XCTAssertEqual(layers.originalOwn.map(\.name), ["Painter"])
        // Reading them writes nothing.
        XCTAssertEqual(files.texts, before)
    }

    func testOverridesThatDontMakeAGoodAgentAreRefusedSayingWhere() throws {
        func refused(_ overrides: String) throws -> String {
            let files = try makeFiles(agents: painter, overrides: overrides)
            var said = ""
            XCTAssertThrowsError(try Cast.layers(in: files.environment)) { said = "\($0)".replacingOccurrences(of: files.overridesFile.path, with: "FILE") }
            return said
        }
        XCTAssertEqual(
            try refused("overrides:\n  builder:\n    color: red\n"),
            "FILE, the overrides of the Builder (builder): color should be a colour like \"#8050C8\", not \"red\"."
        )
        XCTAssertTrue(try refused("overrides:\n  builder:\n    colour: \"#123456\"\n").hasPrefix("FILE: overrides.builder.colour isn't a field of an agent."))
        XCTAssertTrue(try refused("overrides:\n  builder:\n    id: mason\n").contains("the Builder's id, builder, can't be changed"))
        XCTAssertTrue(try refused("override:\n  builder:\n    model: opus\n").hasPrefix("FILE: override isn't a field of the overrides file."))
        XCTAssertEqual(
            try refused("overrides:\n  painter:\n    name: team lead\n"),
            "FILE leaves the Team Lead (team-lead) and the team lead (painter) with the same name. Each agent needs a name of its own: change or take out the override that renames one of them."
        )
    }

    func testOverridesForAnAddedAgentOrForNobodyAreIgnoredWithAWarning() throws {
        let files = try makeFiles(overrides: "overrides:\n  plumber:\n    model: opus\n  roofer:\n    model: opus\n")
        XCTAssertTrue(AddAgent.run(entry: plumber, environment: files.environment).added)
        var warnings: [String] = []
        let layers = try Cast.layers(in: files.environment, warn: { warnings.append($0) })
        XCTAssertEqual(layers.agent("plumber")?.character.model, .sonnet)
        XCTAssertEqual(warnings, [
            "\(files.overridesFile.path) has overrides for the Plumber (plumber), which the Team Lead added: an added agent is changed in the added agents file instead, so they are ignored.",
            "\(files.overridesFile.path) has overrides for \"roofer\", which isn't on the lot: they are ignored unless an agent with that id comes back.",
        ])
    }

    func testALIFE_AGENT_OVERRIDES_FILEChoosesTheOverridesFile() {
        XCTAssertEqual(Cast.overridesFile(in: ["ALIFE_AGENT_OVERRIDES_FILE": "/srv/cast/overrides.yaml"]).path, "/srv/cast/overrides.yaml")
        // Unless it is set, in the state directory.
        XCTAssertEqual(Cast.overridesFile(in: ["ALIFE_STATE_DIR": "/srv/state"]).path, "/srv/state/agent-overrides.yaml")
        XCTAssertEqual(Cast.overridesFile(in: ["ALIFE_STATE_DIR": "/srv/state", "ALIFE_AGENT_OVERRIDES_FILE": ""]).path, "/srv/state/agent-overrides.yaml")
    }

    // MARK: edit-agent

    func testABuiltInAgentIsChangedByItsOverridesOnlyOnceConfirmed() throws {
        let files = try makeFiles(agents: painter)
        let before = files.texts

        // Without --confirmed, it says what would change, and writes nothing.
        let asked = EditAgent.run(id: "builder", entry: "model: opus\n", confirmed: false, environment: files.environment)
        XCTAssertTrue(asked.succeeded, asked.said)
        XCTAssertTrue(asked.said.hasPrefix("The Builder (builder), built into the server, by its overrides, would change like this, in \(files.overridesFile.path), but nothing was changed yet:\n"), asked.said)
        XCTAssertTrue(asked.said.contains("\nBefore:\n  model: haiku\nAfter:\n  model: opus\n"), asked.said)
        XCTAssertTrue(asked.said.hasSuffix("run this again with --confirmed."))
        XCTAssertEqual(files.texts, before)

        // With it, only the overrides file is written.
        let changed = EditAgent.run(id: "Builder", entry: "model: opus\n", confirmed: true, environment: files.environment)
        XCTAssertTrue(changed.succeeded, changed.said)
        XCTAssertTrue(changed.said.hasPrefix("Changed the Builder (builder), built into the server, by its overrides, in \(files.overridesFile.path):\n"), changed.said)
        XCTAssertTrue(changed.said.hasSuffix(EditAgent.comesBack))
        let overrides = try String(contentsOf: files.overridesFile, encoding: .utf8)
        XCTAssertEqual(overrides, AgentOverrides.header + "overrides:\n  builder:\n    model: opus\n")
        XCTAssertEqual(try Cast.loadOverrides(contentsOf: files.overridesFile).entries, ["builder": AgentFields(model: "opus")])
        XCTAssertEqual(try Cast.layers(in: files.environment).agent("builder")?.character.model, .opus)
        var after = files.texts
        after[2] = before[2]
        XCTAssertEqual(after, before, "a file other than the overrides was written")

        // More changes add to it; a field changed back is no longer overridden.
        XCTAssertTrue(EditAgent.run(id: "builder", entry: "helper:\n  tools: [Read, Write]\n", confirmed: true, environment: files.environment).succeeded)
        XCTAssertEqual(try Cast.loadOverrides(contentsOf: files.overridesFile).entries["builder"], AgentFields(model: "opus", helper: HelperFields(tools: ["Read", "Write"])))
        XCTAssertTrue(EditAgent.run(id: "builder", entry: "model: haiku\n", confirmed: true, environment: files.environment).succeeded)
        XCTAssertEqual(try Cast.loadOverrides(contentsOf: files.overridesFile).entries["builder"], AgentFields(helper: HelperFields(tools: ["Read", "Write"])))

        // The Team Lead can change itself, too.
        XCTAssertTrue(EditAgent.run(id: "team-lead", entry: "model: opus\n", confirmed: true, environment: files.environment).succeeded)
        XCTAssertEqual(try Cast.layers(in: files.environment).agent("team-lead")?.character.model, .opus)
    }

    func testAnAgentOfThePersonsOwnIsChangedByItsOverridesNeverInTheAgentsFile() throws {
        let files = try makeFiles(agents: painter)
        let result = EditAgent.run(
            id: "painter", entry: "about: Paints the doors\nhelper:\n  prompt: You paint doors.\n", confirmed: true, environment: files.environment
        )
        XCTAssertTrue(result.succeeded, result.said)
        XCTAssertTrue(result.said.contains("one of the person's own, by its overrides, leaving the agents file as it is"), result.said)
        XCTAssertEqual(try String(contentsOf: files.agentsFile, encoding: .utf8), painter)
        let changed = try XCTUnwrap(Cast.layers(in: files.environment).agent("painter")?.character)
        XCTAssertEqual(changed.about, "Paints the doors")
        XCTAssertEqual(changed.helper.prompt, "You paint doors.")
        XCTAssertEqual(changed.helper.tools, ["Read", "Edit"])
        XCTAssertEqual(changed.role, "You are the Painter.\n\nYou paint the house.")
        XCTAssertEqual(
            try Cast.loadOverrides(contentsOf: files.overridesFile).entries["painter"],
            AgentFields(about: "Paints the doors", helper: HelperFields(prompt: "You paint doors."))
        )
    }

    /// Three agents, with a comment on the second and an example at the end.
    private let crew = """
        # The crew.
        agents:
          - id: painter
            name: Painter
            role: You paint.
            helper: {name: brush, tools: [Read], description: Paints., prompt: Paint.}

          # The plumber fixes the pipes.
          - id: plumber
            name: Plumber
            role: |
              You fix the pipes.

              # Not a comment, but part of the role.
            helper:
              name: wrench
              tools: [Read, Edit]
              description: Fixes pipes.
              prompt: You fix pipes.

          - id: roofer
            name: Roofer
            role: You fix roofs.
            helper: {name: ladder, tools: [Read], description: Climbs., prompt: Climb.}

          # An example:
          # - id: glazier

        """

    func testAnAddedAgentIsWrittenAfreshWhereItIsLeavingTheOthersAndTheCommentsAsTheyAre() throws {
        let plumber = try XCTUnwrap(Cast.decode(crew, from: "added-agents.yaml").first(where: { $0.id == "plumber" }))
        let fields = AgentFields(model: "opus").laid(over: AgentFields(plumber))
        let text = try Cast.replacing("plumber", in: crew, with: fields, source: "added-agents.yaml")
        XCTAssertEqual(text, """
            # The crew.
            agents:
              - id: painter
                name: Painter
                role: You paint.
                helper: {name: brush, tools: [Read], description: Paints., prompt: Paint.}

              # The plumber fixes the pipes.
              - id: plumber
                name: Plumber
                permission_mode: default
                model: opus
                works_in: lot
                changes_things: false
                role: |-
                  You fix the pipes.

                  # Not a comment, but part of the role.
                helper:
                  name: wrench
                  tools:
                    - Read
                    - Edit
                  description: Fixes pipes.
                  prompt: You fix pipes.

              - id: roofer
                name: Roofer
                role: You fix roofs.
                helper: {name: ladder, tools: [Read], description: Climbs., prompt: Climb.}

              # An example:
              # - id: glazier

            """)
        // The last one, before the example.
        let roofer = try XCTUnwrap(Cast.decode(crew, from: "added-agents.yaml").last)
        let reroofed = try Cast.replacing("roofer", in: crew, with: AgentFields(name: "Thatcher").laid(over: AgentFields(roofer)), source: "added-agents.yaml")
        XCTAssertEqual(try Cast.decode(reroofed, from: "added-agents.yaml").map(\.name), ["Painter", "Plumber", "Thatcher"])
        XCTAssertTrue(reroofed.hasSuffix("\n\n  # An example:\n  # - id: glazier\n"), reroofed)
        let rooferStarts = try XCTUnwrap(crew.range(of: "  - id: roofer")).lowerBound
        XCTAssertTrue(reroofed.hasPrefix(String(crew[..<rooferStarts])))
    }

    func testAnAddedAgentIsChangedInTheAddedFileAndNotByOverrides() throws {
        let files = try makeFiles(agents: painter)
        XCTAssertTrue(AddAgent.run(entry: plumber, environment: files.environment).added)
        let addedBefore = try String(contentsOf: files.addedFile, encoding: .utf8)

        let asked = EditAgent.run(id: "plumber", entry: "model: opus\n", confirmed: false, environment: files.environment)
        XCTAssertTrue(asked.succeeded, asked.said)
        XCTAssertTrue(asked.said.contains("an added agent, in the added agents file"), asked.said)
        XCTAssertEqual(try String(contentsOf: files.addedFile, encoding: .utf8), addedBefore)

        let changed = EditAgent.run(id: "plumber", entry: "model: opus\n", confirmed: true, environment: files.environment)
        XCTAssertTrue(changed.succeeded, changed.said)
        XCTAssertEqual(try Cast.load(contentsOf: files.addedFile).map(\.model), [.opus])
        XCTAssertTrue(try String(contentsOf: files.addedFile, encoding: .utf8).hasPrefix(Cast.addedFileHeader.replacingOccurrences(of: "agents:\n", with: "")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.overridesFile.path))
        XCTAssertEqual(try String(contentsOf: files.agentsFile, encoding: .utf8), painter)
        // It has no original to go back to.
        let reset = ResetAgent.run(id: "plumber", fields: [], confirmed: true, environment: files.environment)
        XCTAssertFalse(reset.succeeded)
        XCTAssertEqual(reset.said, "The Plumber (plumber) was added by the Team Lead, so there's no original for it to go back to. Change it with edit-agent instead.\nNothing was changed.")
    }

    func testChangesThatCantBeMadeAreRefusedTouchingNoFile() throws {
        let files = try makeFiles(agents: painter)
        XCTAssertTrue(AddAgent.run(entry: plumber, environment: files.environment).added)
        let before = files.texts
        func refused(_ id: String, _ entry: String) -> String {
            for confirmed in [false, true] {
                let result = EditAgent.run(id: id, entry: entry, confirmed: confirmed, environment: files.environment)
                XCTAssertFalse(result.succeeded, result.said)
                XCTAssertTrue(result.said.hasSuffix("\nNothing was changed."), result.said)
                XCTAssertEqual(files.texts, before, entry)
            }
            return EditAgent.run(id: id, entry: entry, confirmed: true, environment: files.environment).said
                .replacingOccurrences(of: "\nNothing was changed.", with: "")
        }
        XCTAssertEqual(
            refused("builder", "id: mason\nmodel: opus\n"),
            "The Builder's id, builder, can't be changed, since its session, its home and its memories go by it. Leave id out, or add an agent with the new id instead."
        )
        XCTAssertEqual(refused("builder", "name: painter\n"), "The name \"painter\" is already the Painter's (painter). Each agent needs a name of its own.")
        XCTAssertEqual(refused("plumber", "name: Team Lead\n"), "The name \"Team Lead\" is already the Team Lead's (team-lead). Each agent needs a name of its own.")
        XCTAssertEqual(refused("builder", "color: \"#3366cc\"\n"), "The colour #3366cc is already the Painter's (painter). Give the Builder a colour of its own.")
        XCTAssertTrue(refused("builder", "model: gpt\n").hasPrefix("The Builder (builder), changed: model \"gpt\" isn't one of the models"))
        XCTAssertTrue(refused("painter", "helper:\n  tools: []\n").hasPrefix("The Painter (painter), changed: helper.tools is empty."))
        XCTAssertTrue(refused("builder", "colour: \"#123456\"\n").hasPrefix("The changes: colour isn't a field of an agent."))
        XCTAssertEqual(refused("builder", "\n# Nothing.\n"), "There's nothing to change. Give the fields to change as an agent in the file has them, such as model: opus.")
        XCTAssertEqual(refused("builder", "id: builder\n"), "There's nothing to change. Give the fields to change as an agent in the file has them, such as model: opus.")
        XCTAssertEqual(refused("roofer", "model: opus\n"), "There's no agent \"roofer\". The agents on the lot are builder, engineer, team-lead, conservationist, painter, plumber.")

        // The same as it is changes nothing, and says so.
        let same = EditAgent.run(id: "builder", entry: "model: haiku\n", confirmed: true, environment: files.environment)
        XCTAssertTrue(same.succeeded)
        XCTAssertEqual(same.said, "The Builder (builder) already is like that, so nothing was changed.")
        XCTAssertEqual(files.texts, before)
    }

    // MARK: reset-agent

    func testResetAgentPutsTheFieldsNamedOrAllOfThemBack() throws {
        let files = try makeFiles(agents: painter)
        XCTAssertTrue(EditAgent.run(id: "builder", entry: "model: opus\ncolor: \"#123456\"\n", confirmed: true, environment: files.environment).succeeded)
        let edited = try String(contentsOf: files.overridesFile, encoding: .utf8)

        // Without --confirmed, nothing is written.
        let asked = ResetAgent.run(id: "builder", fields: ["model"], confirmed: false, environment: files.environment)
        XCTAssertTrue(asked.succeeded, asked.said)
        XCTAssertTrue(asked.said.contains("Before:\n  model: opus\nAfter:\n  model: haiku\n"), asked.said)
        XCTAssertEqual(try String(contentsOf: files.overridesFile, encoding: .utf8), edited)

        XCTAssertTrue(ResetAgent.run(id: "builder", fields: ["model"], confirmed: true, environment: files.environment).succeeded)
        XCTAssertEqual(try Cast.loadOverrides(contentsOf: files.overridesFile).entries, ["builder": AgentFields(color: "#123456")])

        let unknown = ResetAgent.run(id: "builder", fields: ["colour"], confirmed: true, environment: files.environment)
        XCTAssertFalse(unknown.succeeded)
        XCTAssertTrue(unknown.said.hasPrefix("\"colour\" isn't a field that can be changed."), unknown.said)

        XCTAssertTrue(ResetAgent.run(id: "builder", fields: [], confirmed: true, environment: files.environment).succeeded)
        XCTAssertEqual(try Cast.loadOverrides(contentsOf: files.overridesFile).entries, [:])
        XCTAssertEqual(try Cast.layers(in: files.environment).builtIn, Cast.builtIn)

        let nothing = ResetAgent.run(id: "builder", fields: [], confirmed: true, environment: files.environment)
        XCTAssertTrue(nothing.succeeded)
        XCTAssertEqual(nothing.said, "The Builder (builder) has no such changes to take out, so nothing was changed.")
        XCTAssertEqual(try String(contentsOf: files.agentsFile, encoding: .utf8), painter)
    }

    // MARK: show-agent

    func testShowAgentShowsEveryFieldOfAnyAgentAndWhereItComesFrom() throws {
        let files = try makeFiles(agents: painter)
        XCTAssertTrue(AddAgent.run(entry: plumber, environment: files.environment).added)

        let builder = ShowAgent.run(id: "builder", environment: files.environment)
        XCTAssertTrue(builder.succeeded, builder.said)
        XCTAssertTrue(builder.said.hasPrefix("# The Builder (builder): built into the server, with no changes in \(files.overridesFile.path).\n"), builder.said)
        // What it shows is the agent, every field of it.
        let fields = builder.said.components(separatedBy: "\n").filter { !$0.hasPrefix("#") }.joined(separator: "\n")
        XCTAssertEqual(try Cast.decodeAgent(fields, from: "show-agent"), Character.builder)

        XCTAssertTrue(EditAgent.run(id: "builder", entry: "model: opus\n", confirmed: true, environment: files.environment).succeeded)
        let changed = ShowAgent.run(id: "builder", environment: files.environment).said
        XCTAssertTrue(changed.hasPrefix("# The Builder (builder): built into the server, with changes to model in \(files.overridesFile.path).\n"), changed)
        XCTAssertTrue(changed.contains("\nmodel: opus\n"), changed)

        let all = ShowAgent.run(id: nil, environment: files.environment)
        XCTAssertTrue(all.succeeded)
        XCTAssertEqual(all.said.components(separatedBy: "\n").filter { $0.hasPrefix("# The ") }, [
            "# The Builder (builder): built into the server, with changes to model in \(files.overridesFile.path).",
            "# The a*life Engineer (engineer): built into the server, with no changes in \(files.overridesFile.path).",
            "# The Team Lead (team-lead): built into the server, with no changes in \(files.overridesFile.path).",
            "# The Conservationist (conservationist): built into the server, with no changes in \(files.overridesFile.path).",
            "# The Painter (painter): the person's own, in \(files.agentsFile.path), with no changes in \(files.overridesFile.path).",
            "# The Plumber (plumber): added by the Team Lead, in \(files.addedFile.path).",
        ])
        XCTAssertTrue(all.said.contains("id: team-lead\n"))

        let nobody = ShowAgent.run(id: "roofer", environment: files.environment)
        XCTAssertFalse(nobody.succeeded)
        XCTAssertTrue(nobody.said.hasPrefix("There's no agent \"roofer\"."))
    }

    // MARK: The Team Lead

    func testTheTeamLeadChangesAgentsOnlyOnceThePersonSaysYesAndItsRecruiterKnowsTheCommands() {
        let teamLead = Character.teamLead
        XCTAssertTrue(teamLead.role.contains("You can change any agent on the lot"))
        XCTAssertTrue(teamLead.role.contains("Only once they've clearly said yes to that change"))
        XCTAssertTrue(teamLead.role.contains("its conversation starts over"))
        XCTAssertTrue(teamLead.role.contains("Before you change yourself"))
        XCTAssertTrue(teamLead.helper.description.contains("changed or put back once the person has said yes"))
        let recruiter = teamLead.helper.prompt
        for part in [
            "\"$ALIFE_SERVER_COMMAND\" show-agent --all",
            "\"$ALIFE_SERVER_COMMAND\" edit-agent builder <<'CHANGES'\nmodel: opus\n",
            "\"$ALIFE_SERVER_COMMAND\" edit-agent builder --confirmed <<'CHANGES'",
            "\"$ALIFE_SERVER_COMMAND\" reset-agent builder model --confirmed",
            "ALIFE_AGENT_OVERRIDES_FILE",
        ] {
            XCTAssertTrue(recruiter.contains(part), "the recruiter doesn't know \(part)")
        }
    }
}

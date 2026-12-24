import Foundation

// MARK: - An agent's fields

/// An agent's fields as an agents file writes them, any of which may be
/// left out: all of them, for an agent as it is, or only some, for the
/// changes `edit-agent` is given or an agent's overrides.
///
/// Laid over an agent's own fields (see `laid(over:)`), they are checked as
/// a whole entry is, so whatever an agents file refuses, they refuse too.
struct AgentFields: Equatable, Sendable {
    var id: String?
    var name: String?
    var color: String?
    var avatar: String?
    var permissionMode: String?
    var model: String?
    var worksIn: String?
    var project: ProjectFields?
    var changesThings: Bool?
    var about: String?
    var role: String?
    var helper: HelperFields?

    /// Whether there are no fields here at all.
    var isEmpty: Bool { self == AgentFields() }
}

/// A helper's fields, any of which may be left out.
struct HelperFields: Equatable, Sendable {
    var name: String?
    var tools: [String]?
    var model: String?
    var description: String?
    var prompt: String?

    var isEmpty: Bool { self == HelperFields() }
}

/// A project's fields, as the agents file's `project` has them.
struct ProjectFields: Equatable, Sendable {
    var path: String?
    var repo: String?
    var branch: String?
    var repos: [RepoFields]?
}

/// One of a project's `repos`.
struct RepoFields: Equatable, Sendable {
    var repo: String?
    var branch: String?
}

extension AgentFields {
    /// Every field of `character`, as the agents file would have them.
    init(_ character: Character) {
        self.init(
            id: character.id,
            name: character.name,
            color: character.color,
            avatar: character.avatar,
            permissionMode: character.permissionMode,
            model: character.model?.rawValue,
            changesThings: character.changesThings,
            about: character.about,
            role: character.role,
            helper: HelperFields(
                name: character.helper.name,
                tools: character.helper.tools,
                model: character.helper.model?.rawValue,
                description: character.helper.description,
                prompt: character.helper.prompt
            )
        )
        switch character.workspace {
        case .lot:
            worksIn = "lot"
        case .aLife:
            worksIn = "a-life"
        case .project(let project):
            switch project.source {
            case .directory(let directory):
                self.project = ProjectFields(path: directory.path)
            case .repository(let address, let branch):
                self.project = ProjectFields(repo: address, branch: branch)
            case .repositories(let repositories):
                self.project = ProjectFields(repos: repositories.map { RepoFields(repo: $0.address, branch: $0.branch) })
            }
        }
    }

    /// These fields in place of `base`'s, and `base`'s for the ones left
    /// out here. A helper's fields go one by one; a project goes as a whole,
    /// and so does where the agent works: a `works_in` here takes the
    /// place of `base`'s project, and a project that of its `works_in`.
    func laid(over base: AgentFields) -> AgentFields {
        var result = base
        if let id { result.id = id }
        if let name { result.name = name }
        if let color { result.color = color }
        if let avatar { result.avatar = avatar }
        if let permissionMode { result.permissionMode = permissionMode }
        if let model { result.model = model }
        if let worksIn {
            result.worksIn = worksIn
            result.project = nil
        }
        if let project {
            result.project = project
            result.worksIn = nil
        }
        if let changesThings { result.changesThings = changesThings }
        if let about { result.about = about }
        if let role { result.role = role }
        if let helper { result.helper = helper.laid(over: base.helper ?? HelperFields()) }
        return result
    }

    /// The fields here that aren't as they are in `original`, never the id:
    /// what, laid over `original`, makes these fields. Where the agent works
    /// goes as a whole, if it changed.
    func changes(from original: AgentFields) -> AgentFields {
        var changes = AgentFields()
        if name != original.name { changes.name = name }
        if color != original.color { changes.color = color }
        if avatar != original.avatar { changes.avatar = avatar }
        if permissionMode != original.permissionMode { changes.permissionMode = permissionMode }
        if model != original.model { changes.model = model }
        if worksIn != original.worksIn || project != original.project {
            changes.worksIn = worksIn
            changes.project = project
        }
        if changesThings != original.changesThings { changes.changesThings = changesThings }
        if about != original.about { changes.about = about }
        if role != original.role { changes.role = role }
        if let helper {
            let changed = helper.changes(from: original.helper ?? HelperFields())
            if !changed.isEmpty { changes.helper = changed }
        }
        return changes
    }

    /// The fields that can be named, as the file names them, such as
    /// `model` or `helper.tools`, with `helper` for all of a helper's.
    static let names = [
        "name", "color", "avatar", "permission_mode", "model", "works_in", "project", "changes_things", "about", "role",
        "helper", "helper.name", "helper.tools", "helper.model", "helper.description", "helper.prompt",
    ]

    /// The fields that are here, never the id, as the file names them, such
    /// as `model` and `helper.tools`.
    var fieldNames: [String] {
        var names: [String] = []
        if name != nil { names.append("name") }
        if color != nil { names.append("color") }
        if avatar != nil { names.append("avatar") }
        if permissionMode != nil { names.append("permission_mode") }
        if model != nil { names.append("model") }
        if worksIn != nil { names.append("works_in") }
        if project != nil { names.append("project") }
        if changesThings != nil { names.append("changes_things") }
        if about != nil { names.append("about") }
        if role != nil { names.append("role") }
        if let helper {
            if helper.name != nil { names.append("helper.name") }
            if helper.tools != nil { names.append("helper.tools") }
            if helper.model != nil { names.append("helper.model") }
            if helper.description != nil { names.append("helper.description") }
            if helper.prompt != nil { names.append("helper.prompt") }
        }
        return names
    }

    /// These fields without the one `field` names, such as `model`,
    /// `helper.tools` or all of `helper`; `works_in` and `project` both
    /// stand for where the agent works. Throws if there's no such field.
    func without(_ field: String) throws -> AgentFields {
        var result = self
        switch field {
        case "name": result.name = nil
        case "color": result.color = nil
        case "avatar": result.avatar = nil
        case "permission_mode": result.permissionMode = nil
        case "model": result.model = nil
        case "works_in", "project":
            result.worksIn = nil
            result.project = nil
        case "changes_things": result.changesThings = nil
        case "about": result.about = nil
        case "role": result.role = nil
        case "helper": result.helper = nil
        case "helper.name": result.helper?.name = nil
        case "helper.tools": result.helper?.tools = nil
        case "helper.model": result.helper?.model = nil
        case "helper.description": result.helper?.description = nil
        case "helper.prompt": result.helper?.prompt = nil
        default:
            throw CastError("\"\(field)\" isn't a field that can be changed. The fields are \(Self.names.joined(separator: ", ")).")
        }
        if result.helper?.isEmpty == true { result.helper = nil }
        return result
    }

    /// These fields, only where `fields` has one; where the agent works
    /// whole, if `fields` has `works_in` or `project`.
    func restricted(to fields: AgentFields) -> AgentFields {
        var result = AgentFields()
        if fields.name != nil { result.name = name }
        if fields.color != nil { result.color = color }
        if fields.avatar != nil { result.avatar = avatar }
        if fields.permissionMode != nil { result.permissionMode = permissionMode }
        if fields.model != nil { result.model = model }
        if fields.worksIn != nil || fields.project != nil {
            result.worksIn = worksIn
            result.project = project
        }
        if fields.changesThings != nil { result.changesThings = changesThings }
        if fields.about != nil { result.about = about }
        if fields.role != nil { result.role = role }
        if let wanted = fields.helper, let helper {
            let kept = HelperFields(
                name: wanted.name == nil ? nil : helper.name,
                tools: wanted.tools == nil ? nil : helper.tools,
                model: wanted.model == nil ? nil : helper.model,
                description: wanted.description == nil ? nil : helper.description,
                prompt: wanted.prompt == nil ? nil : helper.prompt
            )
            if !kept.isEmpty { result.helper = kept }
        }
        return result
    }

    // MARK: Written as the file has them

    /// The fields as an agents file writes them, a line or more each,
    /// without the indent or the `- ` of an entry in a list.
    var lines: [String] {
        var lines: [String] = []
        func add(_ key: String, _ value: String?) {
            if let value { lines += YAMLText.lines(key, value) }
        }
        add("id", id)
        add("name", name)
        add("color", color)
        add("avatar", avatar)
        add("permission_mode", permissionMode)
        add("model", model)
        add("works_in", worksIn)
        if let project {
            lines.append("project:")
            lines += YAMLText.nested(project.lines)
        }
        if let changesThings { lines.append("changes_things: \(changesThings)") }
        add("about", about)
        add("role", role)
        if let helper {
            lines.append("helper:")
            lines += YAMLText.nested(helper.lines)
        }
        return lines
    }

    /// The fields as an agents file writes them, as text.
    var yaml: String { lines.joined(separator: "\n") + "\n" }
}

extension HelperFields {
    /// These fields in place of `base`'s, and `base`'s for the ones left out.
    func laid(over base: HelperFields) -> HelperFields {
        HelperFields(
            name: name ?? base.name,
            tools: tools ?? base.tools,
            model: model ?? base.model,
            description: description ?? base.description,
            prompt: prompt ?? base.prompt
        )
    }

    /// The fields here that aren't as they are in `original`.
    func changes(from original: HelperFields) -> HelperFields {
        HelperFields(
            name: name == original.name ? nil : name,
            tools: tools == original.tools ? nil : tools,
            model: model == original.model ? nil : model,
            description: description == original.description ? nil : description,
            prompt: prompt == original.prompt ? nil : prompt
        )
    }

    /// As the file writes them.
    var lines: [String] {
        var lines: [String] = []
        if let name { lines += YAMLText.lines("name", name) }
        if let tools {
            lines.append("tools:")
            lines += tools.map { "  - " + YAMLText.scalar($0) }
        }
        if let model { lines += YAMLText.lines("model", model) }
        if let description { lines += YAMLText.lines("description", description) }
        if let prompt { lines += YAMLText.lines("prompt", prompt) }
        return lines
    }
}

extension ProjectFields {
    /// As the file writes them.
    var lines: [String] {
        var lines: [String] = []
        if let path { lines += YAMLText.lines("path", path) }
        if let repo { lines += YAMLText.lines("repo", repo) }
        if let branch { lines += YAMLText.lines("branch", branch) }
        if let repos {
            lines.append("repos:")
            for repo in repos {
                var item: [String] = []
                if let address = repo.repo { item += YAMLText.lines("repo", address) }
                if let branch = repo.branch { item += YAMLText.lines("branch", branch) }
                lines += item.enumerated().map { place, line in (place == 0 ? "  - " : "    ") + line }
            }
        }
        return lines
    }
}

/// Writing text as YAML, so that it reads back just as it was: plain where
/// that's safe, in a `|-` block for text over several lines, and in double
/// quotes otherwise.
enum YAMLText {
    /// `key: value`, over as many lines as the value needs.
    static func lines(_ key: String, _ value: String) -> [String] {
        if value.contains("\n"), canBeBlock(value) {
            return ["\(key): |-"] + value.components(separatedBy: "\n").map { $0.isEmpty ? "" : "  " + $0 }
        }
        return ["\(key): \(scalar(value))"]
    }

    /// `lines`, indented one step further, but for the blank ones.
    static func nested(_ lines: [String]) -> [String] {
        lines.map { $0.isEmpty ? "" : "  " + $0 }
    }

    /// One line of text, as it is if that's safe, or else in double quotes.
    static func scalar(_ value: String) -> String {
        isPlain(value) ? value : quoted(value)
    }

    /// Words YAML reads as something other than text.
    private static let reserved: Set<String> = ["true", "false", "yes", "no", "on", "off", "null", "y", "n", "~"]

    private static func isPlain(_ value: String) -> Bool {
        guard let first = value.unicodeScalars.first, ("a"..."z").contains(first) || ("A"..."Z").contains(first) else { return false }
        let allowed = value.unicodeScalars.allSatisfy { scalar in
            ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar) || " ._/-,'".unicodeScalars.contains(scalar)
        }
        return allowed && !value.hasSuffix(" ") && !reserved.contains(value.lowercased())
    }

    /// In double quotes, with what can't be there as it is escaped.
    private static func quoted(_ value: String) -> String {
        var text = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\\": text += "\\\\"
            case "\"": text += "\\\""
            case "\n": text += "\\n"
            case "\t": text += "\\t"
            case "\r": text += "\\r"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    text += String(format: "\\u%04X", scalar.value)
                } else {
                    text.unicodeScalars.append(scalar)
                }
            }
        }
        return text + "\""
    }

    /// Whether `value` reads back the same from a `|-` block: it doesn't
    /// start or end with blank space, has no line of spaces alone, and
    /// nothing but line breaks that isn't printed.
    private static func canBeBlock(_ value: String) -> Bool {
        guard value == value.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        let lines = value.components(separatedBy: "\n")
        guard !lines.contains(where: { !$0.isEmpty && $0.allSatisfy { $0 == " " } }) else { return false }
        return !value.unicodeScalars.contains { ($0.value < 0x20 && $0 != "\n") || $0.value == 0x7F }
    }
}

// MARK: - The overrides

/// The changes the Team Lead makes to the built-in agents and the person's
/// own, which the server lays over them: for each agent, by its id, only
/// the fields that are changed. They are kept in the overrides file (see
/// `Cast.overridesFile(in:)`), so that neither the built-in agents nor the
/// person's agents file are ever written, and a built-in agent still
/// updates with the server in every field that isn't overridden.
struct AgentOverrides: Equatable, Sendable {
    /// The file they are in, for errors.
    var source: String
    /// The fields changed of each agent, by its id.
    var entries: [String: AgentFields] = [:]

    /// What the overrides file starts with.
    static let header = """
        # The changes the Team Lead has made to the built-in agents and to the
        # agents in the agents file, which the server lays over them: for each
        # agent, by its id, only the fields that are changed. The server watches
        # this file, so a changed agent comes back as it is now, with a new
        # conversation and its home as it was. The Team Lead writes it with
        # edit-agent, and reset-agent takes changes out again so the original
        # comes back; see "The Team Lead and the added agents" in the server's
        # README. Neither the agents file nor the built-in agents are written.

        """

    /// The text of the overrides file, its agents in the order `order` has
    /// them, and any others after them by id.
    func text(order: [String]) -> String {
        let ids = entries.keys.sorted { first, second in
            let one = order.firstIndex(of: first) ?? order.count, other = order.firstIndex(of: second) ?? order.count
            return one == other ? first < second : one < other
        }
        let kept = ids.filter { entries[$0]?.isEmpty == false }
        guard !kept.isEmpty else { return Self.header + "overrides: {}\n" }
        var lines = ["overrides:"]
        for id in kept {
            guard let fields = entries[id] else { continue }
            lines.append("  \(id):")
            lines += YAMLText.nested(YAMLText.nested(fields.lines))
        }
        return Self.header + lines.joined(separator: "\n") + "\n"
    }
}

extension Cast.Layers {
    /// Lays `overrides` over the built-in agents and the agents file's,
    /// each checked as a whole entry is, and checks that every agent still
    /// has a name of its own. Overrides for an agent that isn't one of
    /// them are left out, and `warn` says so: an added agent is changed in
    /// its own file instead, and one that isn't there may come back.
    mutating func apply(_ overrides: AgentOverrides, warn: (String) -> Void) throws {
        for id in overrides.entries.keys.sorted() where !builtIn.contains(where: { $0.id == id }) && !own.contains(where: { $0.id == id }) {
            if let agent = added.first(where: { $0.id == id }) {
                warn("\(overrides.source) has overrides for the \(agent.name) (\(id)), which the Team Lead added: an added agent is changed in the added agents file instead, so they are ignored.")
            } else {
                warn("\(overrides.source) has overrides for \"\(id)\", which isn't on the lot: they are ignored unless an agent with that id comes back.")
            }
        }
        for index in builtIn.indices {
            builtIn[index] = try overridden(builtIn[index], by: overrides)
        }
        for index in own.indices {
            own[index] = try overridden(own[index], by: overrides)
        }
        let everyone = all
        for (index, character) in everyone.enumerated() {
            if let other = everyone[..<index].first(where: { $0.name.lowercased() == character.name.lowercased() }) {
                throw CastError(
                    "\(overrides.source) leaves the \(other.name) (\(other.id)) and the \(character.name) (\(character.id)) with the same name. Each agent needs a name of its own: change or take out the override that renames one of them."
                )
            }
        }
    }

    /// `character` with its overrides, if it has any, noting it as it was.
    private mutating func overridden(_ character: Character, by overrides: AgentOverrides) throws -> Character {
        guard let fields = overrides.entries[character.id], !fields.isEmpty else { return character }
        let changed = try Cast.applying(fields, to: character, from: "\(overrides.source), the overrides of the \(character.name) (\(character.id))")
        if changed != character { originals[character.id] = character }
        return changed
    }
}

extension Cast {
    /// The overrides file: the one `ALIFE_AGENT_OVERRIDES_FILE` names, or
    /// else `agent-overrides.yaml` in the server's state directory
    /// (`ALIFE_STATE_DIR`).
    static func overridesFile(in environment: [String: String]) -> URL {
        if let path = environment["ALIFE_AGENT_OVERRIDES_FILE"], !path.isEmpty {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        }
        return Players.stateDirectory(in: environment).appendingPathComponent("agent-overrides.yaml")
    }

    /// The overrides in the file at `file`, none if it isn't there.
    static func loadOverrides(contentsOf file: URL) throws -> AgentOverrides {
        guard FileManager.default.fileExists(atPath: file.path) else { return AgentOverrides(source: file.path) }
        let yaml: String
        do {
            yaml = try String(contentsOf: file, encoding: .utf8)
        } catch {
            throw CastError("Couldn't read the overrides file \(file.path): \(error.localizedDescription)")
        }
        return try decodeOverrides(yaml, from: file.path)
    }

    /// `character` with `fields` laid over it, checked as an agent in a file
    /// is. An agent's id can't change: its session, its home and its
    /// memories go by it. `source` says what the fields are in errors.
    static func applying(_ fields: AgentFields, to character: Character, from source: String) throws -> Character {
        if let id = fields.id, id != character.id {
            throw CastError("\(source): the \(character.name)'s id, \(character.id), can't be changed, since its session, its home and its memories go by it. Leave id out, or add an agent with the new id instead.")
        }
        return try decodeAgent(fields.laid(over: AgentFields(character)).yaml, from: source)
    }

    // MARK: Changing an agent

    /// What changing an agent, or taking its changes out, comes to: who it
    /// was and who it becomes, and the file that says so, with its text.
    struct Change: Sendable {
        let before: Character
        let after: Character
        let origin: Origin
        /// The file to write: the overrides file, or the added agents file
        /// for an added agent.
        let file: URL
        /// The file's text once it is changed, or `nil` if there's nothing
        /// to change.
        let text: String?

        /// The fields that change, before and after, as the file writes
        /// them, for the person to see.
        var differences: String {
            let was = AgentFields(before), will = AgentFields(after)
            let changed = will.changes(from: was)
            var lines = ["Before:"]
            let old = was.restricted(to: changed)
            lines += YAMLText.nested(old.lines)
            // Where the agent works is there before as well as after.
            for name in changed.fieldNames where !old.fieldNames.contains(name) && name != "works_in" && name != "project" {
                lines.append("  # \(name): not set")
            }
            lines.append("After:")
            lines += YAMLText.nested(changed.lines)
            return lines.joined(separator: "\n")
        }

        /// Writes the file, making its folder if need be, if there's
        /// anything to change.
        func write() throws {
            guard let text else { return }
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try text.write(to: file, atomically: true, encoding: .utf8)
            } catch {
                throw CastError("Couldn't write \(file.path): \(error.localizedDescription)")
            }
        }
    }

    /// The files the environment says, read: the agents file, the added
    /// agents file and the overrides file, and the layers they make.
    private struct Files {
        let agentsFile: URL
        let addedFile: URL
        let overridesFile: URL
        let own: [Character]
        let added: [Character]
        let overrides: AgentOverrides
        let layers: Layers

        init(_ environment: [String: String]) throws {
            agentsFile = Cast.file(in: environment)
            addedFile = Cast.addedFile(in: environment)
            overridesFile = Cast.overridesFile(in: environment)
            own = try Cast.loadIfThere(contentsOf: agentsFile)
            added = try Cast.loadIfThere(contentsOf: addedFile)
            overrides = try Cast.loadOverrides(contentsOf: overridesFile)
            layers = try Cast.layers(builtIn: Cast.builtIn, own: own, from: agentsFile.path, added: added, from: addedFile.path, overrides: overrides)
        }

        /// The layers with `overrides` instead, or `added`.
        func rebuilt(overrides: AgentOverrides? = nil, added: [Character]? = nil) throws -> Layers {
            try Cast.layers(
                builtIn: Cast.builtIn, own: own, from: agentsFile.path, added: added ?? self.added, from: addedFile.path,
                overrides: overrides ?? self.overrides
            )
        }

        /// The agent `wanted` names, by its id or its name, and where it
        /// comes from.
        func agent(_ wanted: String) throws -> (character: Character, origin: Origin) {
            let wanted = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let found = layers.agent(wanted) else {
                throw CastError("There's no agent \"\(wanted)\". The agents on the lot are \(layers.all.map(\.id).joined(separator: ", ")).")
            }
            return found
        }
    }

    /// What changing the agent `id` names, by its id or its name, with the
    /// fields `entry` gives (see `changes(in:)`) comes to, without writing
    /// anything: `Change.write()` does that.
    ///
    /// A built-in agent, or one in the agents file, is changed by its
    /// overrides, which are only the fields that differ from its original,
    /// so a field changed back is no longer overridden. An added agent is
    /// changed in the added agents file, where its entry is written afresh
    /// and everything else in the file stays as it is.
    ///
    /// Throws, saying why, if the agent isn't there, if the id would change,
    /// if its new name or colour is another agent's, if the changes don't
    /// make a good agent, or if the files are wrong already.
    static func change(_ id: String, with entry: String, in environment: [String: String]) throws -> Change {
        let files = try Files(environment)
        let (agent, origin) = try files.agent(id)
        var fields = try changes(in: entry)
        if let newID = fields.id, newID != agent.id {
            throw CastError("The \(agent.name)'s id, \(agent.id), can't be changed, since its session, its home and its memories go by it. Leave id out, or add an agent with the new id instead.")
        }
        fields.id = nil
        guard !fields.isEmpty else {
            throw CastError("There's nothing to change. Give the fields to change as an agent in the file has them, such as model: opus.")
        }
        let after = try applying(fields, to: agent, from: "The \(agent.name) (\(agent.id)), changed")
        guard after != agent else {
            return Change(before: agent, after: after, origin: origin, file: origin == .added ? files.addedFile : files.overridesFile, text: nil)
        }

        // Each agent's name, and colour, is its own.
        let others = files.layers.all.filter { $0.id != agent.id }
        if let other = others.first(where: { $0.name.lowercased() == after.name.lowercased() }) {
            throw CastError("The name \"\(after.name)\" is already the \(other.name)'s (\(other.id)). Each agent needs a name of its own.")
        }
        if let color = after.color, color.lowercased() != agent.color?.lowercased(),
           let other = others.first(where: { $0.color?.lowercased() == color.lowercased() }) {
            throw CastError("The colour \(color) is already the \(other.name)'s (\(other.id)). Give the \(after.name) a colour of its own.")
        }

        switch origin {
        case .builtIn, .agentsFile:
            let original = files.layers.originals[agent.id] ?? agent
            var overrides = files.overrides
            let changed = AgentFields(after).changes(from: AgentFields(original))
            overrides.entries[agent.id] = changed.isEmpty ? nil : changed
            guard try files.rebuilt(overrides: overrides).agent(agent.id)?.character == after else {
                throw CastError("The \(agent.name) (\(agent.id)) couldn't be changed that way. Nothing was written.")
            }
            return Change(before: agent, after: after, origin: origin, file: files.overridesFile, text: overrides.text(order: files.layers.all.map(\.id)))
        case .added:
            let yaml: String
            do {
                yaml = try String(contentsOf: files.addedFile, encoding: .utf8)
            } catch {
                throw CastError("Couldn't read the added agents file \(files.addedFile.path): \(error.localizedDescription)")
            }
            let text = try replacing(agent.id, in: yaml, with: AgentFields(after), source: files.addedFile.path)
            let added = try decode(text, from: files.addedFile.path)
            guard try files.rebuilt(added: added).agent(agent.id)?.character == after else {
                throw CastError("The \(agent.name) (\(agent.id)) couldn't be changed that way. Nothing was written.")
            }
            return Change(before: agent, after: after, origin: origin, file: files.addedFile, text: text)
        }
    }

    /// What taking the changes made to the agent `id` names out again comes
    /// to, so that it is as the server or the agents file has it: those to
    /// the `fields` named, such as `model` or `helper.tools`, or all of them
    /// if none are named. Nothing is written: `Change.write()` does that.
    ///
    /// Throws, saying why, if the agent isn't there, if it is an added agent,
    /// which has no original to go back to, if a field isn't one there is,
    /// or if the agent couldn't be as it was, such as when another agent
    /// has taken its name since.
    static func reset(_ id: String, fields names: [String], in environment: [String: String]) throws -> Change {
        let files = try Files(environment)
        let (agent, origin) = try files.agent(id)
        if origin == .added {
            throw CastError("The \(agent.name) (\(agent.id)) was added by the Team Lead, so there's no original for it to go back to. Change it with edit-agent instead.")
        }
        var overrides = files.overrides
        var fields = overrides.entries[agent.id] ?? AgentFields()
        if names.isEmpty {
            fields = AgentFields()
        } else {
            for name in names {
                fields = try fields.without(name)
            }
        }
        overrides.entries[agent.id] = fields.isEmpty ? nil : fields
        guard let after = try files.rebuilt(overrides: overrides).agent(agent.id)?.character else {
            throw CastError("The \(agent.name) (\(agent.id)) couldn't be put back. Nothing was written.")
        }
        let text = overrides == files.overrides ? nil : overrides.text(order: files.layers.all.map(\.id))
        return Change(before: agent, after: after, origin: origin, file: files.overridesFile, text: text)
    }

    // MARK: Showing an agent

    /// Every field of the agent `id` names, by its id or its name, or of
    /// every agent on the lot if `id` is `nil`, as the agents file writes
    /// them, each after a line that says where it comes from and which of
    /// its fields are overridden.
    static func show(_ id: String?, in environment: [String: String]) throws -> String {
        let files = try Files(environment)
        let agents: [(character: Character, origin: Origin)]
        if let id {
            agents = try [files.agent(id)]
        } else {
            agents = files.layers.builtIn.map { (character: $0, origin: Origin.builtIn) }
                + files.layers.own.map { (character: $0, origin: Origin.agentsFile) }
                + files.layers.added.map { (character: $0, origin: Origin.added) }
        }
        return agents.map { entry -> String in
            let agent = entry.character, origin = entry.origin
            let fields = AgentFields(agent)
            var lines: [String] = []
            let overridden = files.overrides.entries[agent.id]?.fieldNames ?? []
            let changes = overridden.isEmpty
                ? "with no changes in \(files.overridesFile.path)"
                : "with changes to \(overridden.joined(separator: ", ")) in \(files.overridesFile.path)"
            switch origin {
            case .builtIn:
                lines.append("# The \(agent.name) (\(agent.id)): built into the server, \(changes).")
            case .agentsFile:
                lines.append("# The \(agent.name) (\(agent.id)): the person's own, in \(files.agentsFile.path), \(changes).")
            case .added:
                lines.append("# The \(agent.name) (\(agent.id)): added by the Team Lead, in \(files.addedFile.path).")
            }
            var unset: [String] = []
            if fields.color == nil { unset.append("color (the front ends choose)") }
            if fields.avatar == nil { unset.append("avatar (none)") }
            if fields.model == nil { unset.append("model (Claude Code's own default)") }
            if fields.about == nil { unset.append("about") }
            if fields.helper?.model == nil { unset.append("helper.model (its agent's model)") }
            if !unset.isEmpty { lines.append("# Not set: \(unset.joined(separator: ", ")).") }
            lines += fields.lines
            return lines.joined(separator: "\n")
        }.joined(separator: "\n\n") + "\n"
    }
}

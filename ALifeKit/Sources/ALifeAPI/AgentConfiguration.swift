import Foundation

/// How one character is set up, as the server runs it: who it is told it is,
/// the helper it can send off, where it works and which tools it has. What
/// `GET /v1/agents/{id}/configuration` answers, for a front end to show.
public struct AgentConfiguration: Codable, Equatable, Identifiable, Sendable {
    /// The session's id, such as `builder`.
    public let id: String
    public var name: String
    /// What the character is for, in a line, if it has one.
    public var about: String?
    /// Where the agent comes from.
    public var source: Source
    /// Who the character is: the whole text added to Claude Code's own
    /// system prompt, as it was passed, including what it is told about
    /// handing files over once its conversation has a folder for them.
    public var role: String
    /// Claude Code's permission mode, which decides what it asks you about.
    public var permissionMode: String
    /// The model it runs on now, if it isn't Claude Code's own default.
    public var model: ClaudeModel?
    /// The model the agents file gives it, if any.
    public var fileModel: ClaudeModel?
    /// Where its session works.
    public var workspace: Workspace
    /// The helper it sends off.
    public var helper: Helper
    /// The directories it may read and write besides its workspace, such as
    /// its conversation's folder for files.
    public var extraDirectories: [String]
    /// The tools Claude Code says the session has, once it has started.
    /// `nil` before that, and for a character that isn't played by Claude Code.
    public var tools: [String]?

    public init(
        id: String, name: String, about: String? = nil, source: Source, role: String, permissionMode: String,
        model: ClaudeModel? = nil, fileModel: ClaudeModel? = nil, workspace: Workspace, helper: Helper,
        extraDirectories: [String] = [], tools: [String]? = nil
    ) {
        self.id = id
        self.name = name
        self.about = about
        self.source = source
        self.role = role
        self.permissionMode = permissionMode
        self.model = model
        self.fileModel = fileModel
        self.workspace = workspace
        self.helper = helper
        self.extraDirectories = extraDirectories
        self.tools = tools
    }

    /// Where an agent comes from.
    public enum Source: String, Codable, Sendable {
        /// Built into the server.
        case builtIn = "built-in"
        /// Your own, in the agents file.
        case agentsFile = "agents-file"
        /// Added by the Team Lead.
        case added
    }

    /// Where a character's session works.
    public struct Workspace: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable {
            /// The lot, which the characters share.
            case lot
            /// A checkout of a*life itself.
            case aLife = "a-life"
            /// A project of your own.
            case project
        }

        public var kind: Kind
        /// For a project, its directory or the repositories it is cloned from.
        public var detail: String?

        public init(kind: Kind, detail: String? = nil) {
            self.kind = kind
            self.detail = detail
        }
    }

    /// The helper (subagent) a character sends off, as it is defined for
    /// its session.
    public struct Helper: Codable, Equatable, Sendable {
        public var name: String
        /// When to use it.
        public var description: String
        /// Its own system prompt.
        public var prompt: String
        public var tools: [String]
        /// The model it runs on, or `nil` for its character's.
        public var model: ClaudeModel?

        public init(name: String, description: String, prompt: String, tools: [String], model: ClaudeModel? = nil) {
            self.name = name
            self.description = description
            self.prompt = prompt
            self.tools = tools
            self.model = model
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, name, about, source, role, model, workspace, helper, tools
        case permissionMode = "permission_mode"
        case fileModel = "file_model"
        case extraDirectories = "extra_directories"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        about = try container.decodeIfPresent(String.self, forKey: .about)
        source = try container.decode(Source.self, forKey: .source)
        role = try container.decode(String.self, forKey: .role)
        permissionMode = try container.decode(String.self, forKey: .permissionMode)
        model = try container.decodeIfPresent(ClaudeModel.self, forKey: .model)
        fileModel = try container.decodeIfPresent(ClaudeModel.self, forKey: .fileModel)
        workspace = try container.decode(Workspace.self, forKey: .workspace)
        helper = try container.decode(Helper.self, forKey: .helper)
        extraDirectories = try container.decodeIfPresent([String].self, forKey: .extraDirectories) ?? []
        tools = try container.decodeIfPresent([String].self, forKey: .tools)
    }

    /// The configuration as plain text, to read and copy.
    public var text: String {
        var lines: [String] = [name, ""]
        if let about { lines += [about, ""] }
        lines.append("Id: \(id)")
        switch source {
        case .builtIn: lines.append("From: built into the server")
        case .agentsFile: lines.append("From: your agents file")
        case .added: lines.append("From: added by the Team Lead")
        }
        lines.append("Permission mode: \(permissionMode)")
        lines.append("Model: \(model?.rawValue ?? "Claude Code's default")")
        if let fileModel, fileModel != model { lines.append("Model in the agents file: \(fileModel.rawValue)") }
        switch workspace.kind {
        case .lot: lines.append("Works in: the lot")
        case .aLife: lines.append("Works in: the a*life checkout")
        case .project: lines.append("Works in: a project" + (workspace.detail.map { " (\($0))" } ?? ""))
        }
        if !extraDirectories.isEmpty {
            lines.append("Also reads and writes in: " + extraDirectories.joined(separator: ", "))
        }
        lines.append("Tools: " + (tools.map { $0.joined(separator: ", ") } ?? "not known until its session has started"))
        lines += ["", "Instructions", "", role, ""]
        lines += ["Helper: \(helper.name)", ""]
        lines.append("When to use it: \(helper.description)")
        lines.append("Model: \(helper.model?.rawValue ?? "its character's")")
        lines.append("Tools: " + helper.tools.joined(separator: ", "))
        lines += ["", "Its instructions", "", helper.prompt]
        return lines.joined(separator: "\n")
    }
}

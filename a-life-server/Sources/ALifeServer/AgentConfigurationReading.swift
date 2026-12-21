import ALifeAPI
import Foundation

extension AgentConfiguration {
    /// The configuration of `character`, read from the CLI `arguments` it
    /// is started with, so it shows what is run and not what was meant, and
    /// from the `tools` its session said it has, once it has started.
    init(_ character: Character, origin: Cast.Origin, arguments: [String], tools: [String]? = nil) {
        func value(after flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        let agents = value(after: "--agents").flatMap { try? JSONValue.decode(Data($0.utf8)) }
        let definition = agents?.object?.first
        let helper = AgentConfiguration.Helper(
            name: definition?.key ?? character.helper.name,
            description: definition?.value["description"]?.string ?? character.helper.description,
            prompt: definition?.value["prompt"]?.string ?? character.helper.prompt,
            tools: definition?.value["tools"]?.array?.compactMap(\.string) ?? character.helper.tools,
            model: definition?.value["model"]?.string.flatMap(ClaudeModel.init(rawValue:))
        )
        var directories: [String] = []
        for (index, argument) in arguments.enumerated() where argument == "--add-dir" && arguments.indices.contains(index + 1) {
            directories.append(arguments[index + 1])
        }
        let source: Source
        switch origin {
        case .builtIn: source = .builtIn
        case .agentsFile: source = .agentsFile
        case .added: source = .added
        }
        let workspace: Workspace
        switch character.workspace {
        case .lot:
            workspace = Workspace(kind: .lot)
        case .aLife:
            workspace = Workspace(kind: .aLife)
        case .project(let project):
            switch project.source {
            case .directory(let url):
                workspace = Workspace(kind: .project, detail: url.path)
            case .repository(let address, let branch):
                workspace = Workspace(kind: .project, detail: address + (branch.map { " on \($0)" } ?? ""))
            case .repositories(let repositories):
                workspace = Workspace(kind: .project, detail: repositories.map(\.address).joined(separator: ", "))
            }
        }
        self.init(
            id: character.id, name: character.name, about: character.about, source: source,
            role: value(after: "--append-system-prompt") ?? character.role,
            permissionMode: value(after: "--permission-mode") ?? character.permissionMode,
            model: value(after: "--model").flatMap(ClaudeModel.init(rawValue:)),
            fileModel: character.model, workspace: workspace, helper: helper, extraDirectories: directories, tools: tools
        )
    }
}

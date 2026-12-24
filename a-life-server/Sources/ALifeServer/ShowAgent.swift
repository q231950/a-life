import Foundation

/// `ALifeServer show-agent <id>` (or `show-agent --all`): says everything
/// about an agent as the server has it, every field of its entry as the
/// agents file writes them, the overrides laid over it included, with where
/// it comes from (built in, the person's own in the agents file, or added)
/// and which of its fields are changed. The Team Lead's recruiter runs it to
/// read an agent before it changes it, the built-in agents included, which
/// aren't in any file it can read. It changes nothing, and nothing else of
/// the server starts.
enum ShowAgent {
    /// The command's name, as it is given to the server.
    static let command = "show-agent"

    /// What follows the command to show every agent on the lot.
    static let all = "--all"

    /// Every field of the agent `id` names, by its id or its name, or of
    /// every agent if `id` is `nil`, as the files the environment says have
    /// them; and whether that went well.
    static func run(id: String?, environment: [String: String]) -> (succeeded: Bool, said: String) {
        do {
            return (true, try Cast.show(id, in: environment))
        } catch {
            return (false, "\(error)")
        }
    }

    /// Runs the command with what came after its name on the command line,
    /// and returns the status to exit with.
    static func main(_ arguments: [String]) -> Int32 {
        let id: String?
        if arguments == [all] {
            id = nil
        } else if arguments.count == 1, let first = arguments.first, !first.hasPrefix("-") {
            id = first
        } else {
            FileHandle.standardError.write(Data("Give the id or the name of the agent to show, such as: show-agent builder, or \(all) for every agent.\n".utf8))
            return 1
        }
        let (succeeded, said) = run(id: id, environment: ProcessInfo.processInfo.environment)
        (succeeded ? FileHandle.standardOutput : FileHandle.standardError).write(Data((said.hasSuffix("\n") ? said : said + "\n").utf8))
        return succeeded ? 0 : 1
    }
}

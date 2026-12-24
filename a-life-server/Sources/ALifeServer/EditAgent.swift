import Foundation

/// `ALifeServer edit-agent <id> [--confirmed]`: changes an agent on the lot,
/// any agent, with the fields to change on standard input (or from the file
/// named after the id), as an agent in the agents file has them. The
/// running server watches the files it writes, so the agent comes back as
/// it is now straight away, with a new conversation and its home as it
/// was; with no server running, it is changed when the server next starts.
/// The Team Lead's recruiter runs it, once the person has said yes, with the
/// command and the files the server gives its session.
///
/// A built-in agent, or one of the person's own, is changed by its
/// overrides, in `ALIFE_AGENT_OVERRIDES_FILE`, which the server lays over
/// it: the built-in agents and the agents file are never written. An added
/// agent is changed where it is, in `ALIFE_ADDED_AGENTS_FILE`. See
/// `Cast.change(_:with:in:)`.
///
/// Without `--confirmed` it only says what would change, before and after,
/// and writes nothing, so that the change can be shown to the person first.
/// It refuses a new id, a name or a colour another agent has, and anything
/// the server would refuse in a file, and then writes nothing either.
/// Nothing else of the server starts.
enum EditAgent {
    /// The command's name, as it is given to the server.
    static let command = "edit-agent"

    /// What has to follow the agent's id for it to be changed: that the
    /// person has said yes.
    static let confirmed = "--confirmed"

    /// Changes the agent `id` names, by its id or its name, with the fields
    /// `entry` gives, if `confirmed`, or else only says what would change;
    /// and says what became of it: whether it went well, and what to say.
    static func run(id: String, entry: String, confirmed: Bool, environment: [String: String]) -> (succeeded: Bool, said: String) {
        do {
            let change = try Cast.change(id, with: entry, in: environment)
            let agent = change.before
            guard change.text != nil else {
                return (true, "The \(agent.name) (\(agent.id)) already is like that, so nothing was changed.")
            }
            let whose = whose(change)
            guard confirmed else {
                return (true, "The \(agent.name) (\(agent.id)), \(whose), would change like this, in \(change.file.path), but nothing was changed yet:\n\(change.differences)\nShow the person the change, and only once they say yes to it, run this again with \(Self.confirmed).")
            }
            try change.write()
            return (true, "Changed the \(change.after.name) (\(agent.id)), \(whose), in \(change.file.path):\n\(change.differences)\n\(Self.comesBack)")
        } catch {
            return (false, "\(error)\nNothing was changed.")
        }
    }

    /// What becomes of a changed agent, to say after it.
    static let comesBack = "They come back as they are now straight away if the server is running, and otherwise when it next starts: their conversation starts over, and their home, with their memories and notes, stays as it is."

    /// Where the changed agent comes from, and so where it is changed.
    static func whose(_ change: Cast.Change) -> String {
        switch change.origin {
        case .builtIn: return "built into the server, by its overrides"
        case .agentsFile: return "one of the person's own, by its overrides, leaving the agents file as it is"
        case .added: return "an added agent, in the added agents file"
        }
    }

    /// Runs the command with what came after its name on the command line,
    /// and returns the status to exit with.
    static func main(_ arguments: [String]) -> Int32 {
        let rest = arguments.filter { $0 != confirmed }
        guard (1...2).contains(rest.count), let id = rest.first, !id.hasPrefix("-") else {
            FileHandle.standardError.write(Data("Give the id of the agent to change, and the fields to change on standard input, such as: edit-agent painter \(confirmed) <<< 'model: opus'\n".utf8))
            return 1
        }
        let entry: String
        if rest.count == 2, rest[1] != "-" {
            let path = rest[1]
            guard let text = try? String(contentsOfFile: (path as NSString).expandingTildeInPath, encoding: .utf8) else {
                FileHandle.standardError.write(Data("Couldn't read the changes from \(path).\n".utf8))
                return 1
            }
            entry = text
        } else {
            entry = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        }
        let (succeeded, said) = run(id: id, entry: entry, confirmed: arguments.contains(confirmed), environment: ProcessInfo.processInfo.environment)
        (succeeded ? FileHandle.standardOutput : FileHandle.standardError).write(Data((said + "\n").utf8))
        return succeeded ? 0 : 1
    }
}

import Foundation

/// `ALifeServer reset-agent <id> [field...] [--confirmed]`: takes the changes
/// `edit-agent` made to a built-in agent, or one of the person's own, out of
/// the overrides file again, so the agent is as the server or the agents
/// file has it: those to the fields named, such as `model` or
/// `helper.tools`, or all of them. The running server watches the file, so
/// the agent comes back as it is now straight away. The Team Lead's
/// recruiter runs it, once the person has said yes.
///
/// Without `--confirmed` it only says what would change, and writes
/// nothing. An added agent has no original to go back to, and it says so.
/// Nothing else of the server starts.
enum ResetAgent {
    /// The command's name, as it is given to the server.
    static let command = "reset-agent"

    /// What has to follow for the changes to be taken out: that the person
    /// has said yes.
    static let confirmed = "--confirmed"

    /// Takes the changes to `fields` (or all of them) of the agent `id`
    /// names out, if `confirmed`, or else only says what would change; and
    /// says what became of it: whether it went well, and what to say.
    static func run(id: String, fields: [String], confirmed: Bool, environment: [String: String]) -> (succeeded: Bool, said: String) {
        do {
            let change = try Cast.reset(id, fields: fields, in: environment)
            let agent = change.before
            guard change.text != nil else {
                return (true, "The \(agent.name) (\(agent.id)) has no such changes to take out, so nothing was changed.")
            }
            guard confirmed else {
                return (true, "Taking the changes out of \(change.file.path) would make the \(agent.name) (\(agent.id)) like this, but nothing was changed yet:\n\(change.differences)\nShow the person, and only once they say yes to it, run this again with \(Self.confirmed).")
            }
            try change.write()
            return (true, "Took the changes to the \(change.after.name) (\(agent.id)) out of \(change.file.path):\n\(change.differences)\n\(EditAgent.comesBack)")
        } catch {
            return (false, "\(error)\nNothing was changed.")
        }
    }

    /// Runs the command with what came after its name on the command line,
    /// and returns the status to exit with.
    static func main(_ arguments: [String]) -> Int32 {
        let rest = arguments.filter { $0 != confirmed }
        guard let id = rest.first, !id.hasPrefix("-") else {
            FileHandle.standardError.write(Data("Give the id of the agent, and the fields to put back if not all of them, such as: reset-agent builder model \(confirmed)\n".utf8))
            return 1
        }
        let (succeeded, said) = run(
            id: id, fields: Array(rest.dropFirst()), confirmed: arguments.contains(confirmed), environment: ProcessInfo.processInfo.environment
        )
        (succeeded ? FileHandle.standardOutput : FileHandle.standardError).write(Data((said + "\n").utf8))
        return succeeded ? 0 : 1
    }
}

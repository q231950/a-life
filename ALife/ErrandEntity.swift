import ALifeClient
import AppIntents
import Foundation

/// A task sent to a character, to Siri and Shortcuts: what a shortcut can
/// carry on with after sending one, or after checking on it. It is the
/// agent, the task, its eight-word summary as its title, and how it was
/// getting on when it was made, with the character's reply once it has
/// finished (on this device only).
struct ErrandEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Task"
    static let defaultQuery = ErrandQuery()

    /// `session/conversation/message`.
    let id: String
    let sessionID: String
    @Property(title: "Agent")
    var agentName: String
    @Property(title: "Task")
    var task: String
    /// The task in at most eight words.
    @Property(title: "Summary")
    var summary: String
    /// How it was getting on when this was made, in a sentence.
    @Property(title: "Progress")
    var progress: String
    /// Whether there is nothing more to wait for.
    @Property(title: "Is over")
    var isOver: Bool
    /// What the character said last, once it has finished.
    @Property(title: "Reply")
    var reply: String?
    var sentAt: Date

    /// `progress` is how it is getting on, if that has been looked up.
    init(_ errand: Errand, progress: ErrandProgress? = nil) {
        // The plain stored properties first: setting a `@Property` goes
        // through `self`, which has to be whole by then.
        id = errand.id
        sessionID = errand.sessionID
        sentAt = errand.sentAt
        agentName = errand.agentName
        task = errand.task
        summary = errand.title
        self.progress = progress?.sentence(agent: errand.agentName, task: errand.title, time: IntentServices.time)
            ?? "Sent to \(errand.agentName)."
        isOver = progress?.isOver ?? false
        if case .finished(let reply)? = progress { self.reply = reply }
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(summary)",
            subtitle: "\(agentName), \(sentAt.formatted(date: .omitted, time: .shortened))",
            image: .init(systemName: "figure.walk")
        )
    }
}

/// Finds the tasks sent from this device, from the last few kept in the App
/// Group, newest first, and by their words.
struct ErrandQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [ErrandEntity] {
        IntentServices.errands.recent().filter { identifiers.contains($0.id) }.map { ErrandEntity($0) }
    }

    func entities(matching string: String) async throws -> [ErrandEntity] {
        let wanted = string.lowercased()
        return IntentServices.errands.recent()
            .filter { $0.task.lowercased().contains(wanted) || $0.title.lowercased().contains(wanted) || $0.agentName.lowercased().contains(wanted) }
            .map { ErrandEntity($0) }
    }

    func suggestedEntities() async throws -> [ErrandEntity] {
        IntentServices.errands.recent().map { ErrandEntity($0) }
    }
}

import ALifeClient
import AppIntents
import Foundation

/// A task sent to a character, to Siri and Shortcuts: what a shortcut can
/// carry on with after sending one. For now it is what the send knew: the
/// agent, the task, and its summary as the title.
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
    var sentAt: Date

    init(_ errand: Errand) {
        id = errand.id
        sessionID = errand.sessionID
        agentName = errand.agentName
        task = errand.task
        summary = errand.title
        sentAt = errand.sentAt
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
/// Group.
struct ErrandQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [ErrandEntity] {
        RecentErrands.all.filter { identifiers.contains($0.id) }.map(ErrandEntity.init)
    }

    func entities(matching string: String) async throws -> [ErrandEntity] {
        let wanted = string.lowercased()
        return RecentErrands.all
            .filter { $0.task.lowercased().contains(wanted) || $0.title.lowercased().contains(wanted) }
            .map(ErrandEntity.init)
    }

    func suggestedEntities() async throws -> [ErrandEntity] {
        RecentErrands.all.map(ErrandEntity.init)
    }
}

/// The last few tasks sent, newest first, in the App Group, so that one
/// returned to a shortcut can be found again. (A fuller store, with
/// progress, comes with following tasks up.)
enum RecentErrands {
    private static let key = "ALife.recentErrands"
    private static let kept = 20

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: AppGroupServerURLStore.groupName) ?? .standard
    }

    static var all: [Errand] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Errand].self, from: $0) } ?? []
    }

    static func keep(_ errand: Errand) {
        let recent = ([errand] + all.filter { $0.id != errand.id }).prefix(kept)
        defaults.set(try? JSONEncoder().encode(Array(recent)), forKey: key)
    }
}

import ALifeClient
import AppIntents
import Foundation

/// A character on the lot, to Siri, Shortcuts and Spotlight.
struct AgentEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Agent"
    static let defaultQuery = AgentQuery()

    /// The session id: `builder`, `engineer`, …
    let id: String
    @Property(title: "Name")
    var name: String
    /// What the character is for, in a line, if the server says.
    @Property(title: "About")
    var about: String?
    /// The shirt, as `#RRGGBB`.
    var color: String?
    /// What it is doing: "Free", "Working: Edit", "Waiting for you".
    var status: String
    /// When the server last said so, if it couldn't be asked just now.
    var asOf: Date?
    /// Whether it is on the lot. Not once it has left, though a saved
    /// shortcut still shows its name.
    var isOnTheLot: Bool

    init(id: String, name: String, about: String? = nil, color: String? = nil, status: String = "Free", asOf: Date? = nil, isOnTheLot: Bool = true) {
        // The plain stored properties first: setting a `@Property` goes
        // through `self`, which has to be whole by then.
        self.id = id
        self.color = color
        self.status = status
        self.asOf = asOf
        self.isOnTheLot = isOnTheLot
        self.name = name
        self.about = about
    }

    init(_ agent: LotAgent, asOf: Date? = nil, isOnTheLot: Bool = true) {
        self.init(id: agent.id, name: agent.name, about: agent.about, color: agent.color, status: agent.status, asOf: asOf, isOnTheLot: isOnTheLot)
    }

    /// Its name, with what it is for under it, or what it is doing ("Working:
    /// Edit") if the server doesn't say; "as of 10:42" when the server
    /// couldn't be asked, or that it has left.
    var displayRepresentation: DisplayRepresentation {
        var subtitle = about ?? status
        if !isOnTheLot {
            subtitle = "Not on the lot any more"
        } else if let asOf {
            subtitle += ", as of \(asOf.formatted(date: .omitted, time: .shortened))"
        }
        return DisplayRepresentation(
            title: "\(name)",
            subtitle: "\(subtitle)",
            image: .init(systemName: "person.crop.circle.fill")
        )
    }
}

/// Finds characters for Siri and Shortcuts, from the server through
/// `AgentDirectory`, and from what it last said when the server can't be
/// reached.
struct AgentQuery: EntityStringQuery, EnumerableEntityQuery {
    /// The characters with these ids: those on the lot, and for one that
    /// has left, the name it had, so that a saved shortcut still opens and
    /// shows it. Running it then says the character isn't on the lot.
    func entities(for identifiers: [String]) async throws -> [AgentEntity] {
        let listing = await IntentServices.roster()
        var found: [AgentEntity] = []
        for id in identifiers {
            if let agent = listing.agents.first(where: { $0.id == id }) {
                found.append(AgentEntity(agent, asOf: listing.asOf))
            } else if let known = await IntentServices.directory.agent(withID: id) {
                found.append(AgentEntity(known.agent, asOf: known.asOf, isOnTheLot: known.isOnTheLot))
            }
        }
        return found
    }

    func entities(matching string: String) async throws -> [AgentEntity] {
        let listing = await IntentServices.roster()
        return AgentMatcher.match(string, in: listing.agents).map { AgentEntity($0, asOf: listing.asOf) }
    }

    func suggestedEntities() async throws -> [AgentEntity] {
        try await allEntities()
    }

    func allEntities() async throws -> [AgentEntity] {
        let listing = await IntentServices.roster()
        return listing.agents.map { AgentEntity($0, asOf: listing.asOf) }
    }
}

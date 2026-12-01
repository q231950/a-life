import Foundation

/// A building that is planned but not yet built: you chose where it goes,
/// and the Builder is to build it exactly there. The server keeps its tiles
/// for it, so nothing else can go on them, until the file it names stands on
/// exactly its area, or it is torn up. A front end shows it as a hologram
/// over an outline on the grass.
public struct Blueprint: Codable, Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    /// What it is to be, in lowercase, such as `restaurant`.
    public let kind: String
    /// What it is to be called, such as `Luigi's`.
    public let name: String
    /// The file the Builder is to write for it, such as `buildings/luigis.md`.
    public let file: String
    /// The tiles it is to stand on.
    public let area: LotArea

    public init(id: String, kind: String, name: String, file: String, area: LotArea) {
        self.id = id
        self.kind = kind
        self.name = name
        self.file = file
        self.area = area
    }

    /// The Builder's id, whom the server tells to build on a blueprint.
    public static let builderID = "builder"
}

/// Asks the server to keep `area` for a new building of `kind`, pushing
/// aside what is in the way to where `moves` says, as `MakeRoom` worked it
/// out on the lot the front end has. The server works it out again on the
/// lot as it is, and refuses if it comes out differently.
public struct DrawBlueprintRequest: Codable, Equatable, Sendable {
    /// What it is to be, such as `restaurant`.
    public var kind: String
    /// What it is to be called, if you gave it a name.
    public var name: String?
    public var area: LotArea
    /// The new area of each thing pushed aside, by its id.
    public var moves: [String: LotArea]

    public init(kind: String, name: String? = nil, area: LotArea, moves: [String: LotArea] = [:]) {
        self.kind = kind
        self.name = name
        self.area = area
        self.moves = moves
    }
}

import Foundation

/// A little picture a character wears as its face: a robot or a monster in
/// black-and-white pixel art, one ink on a clear background, so it is as
/// clear on an e-ink or OLED screen, such as the Light Phone's, as it is in
/// the app. `GET /v1/avatars` lists every one the server has, and each front
/// end draws them itself, at any size, as crisp squares.
///
/// The server keeps the avatars; a character wears one by its `id`, which
/// the agents file's `avatar` gives it and a front end's avatar picker can
/// change. Front ends take an id as it is, without reading anything into
/// it.
public struct Avatar: Codable, Hashable, Identifiable, Sendable {
    /// Whether it is a robot or a monster.
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case robot
        case monster

        /// What a group of them is called: "Robots", "Monsters".
        public var title: String {
            switch self {
            case .robot: "Robots"
            case .monster: "Monsters"
            }
        }
    }

    /// One inked pixel, `x` from the left and `y` from the top.
    public struct Pixel: Hashable, Sendable {
        public let x: Int
        public let y: Int

        public init(x: Int, y: Int) {
            self.x = x
            self.y = y
        }
    }

    /// Short, fixed and its own, such as `bolt`: what the agents file and
    /// the sessions name it by. It never changes, whatever its name.
    public let id: String
    /// Its name, to show: "Bolt", "Fang".
    public let name: String
    public let kind: Kind
    /// The grid, top row first, each row `side` pixels of `ink` and `blank`.
    public let rows: [String]

    /// How many pixels each avatar is across and down.
    public static let side = 12
    /// A pixel with ink in it.
    public static let ink: Swift.Character = "#"
    /// A clear pixel.
    public static let blank: Swift.Character = "."

    public init(id: String, name: String, kind: Kind, rows: [String]) {
        self.id = id
        self.name = name
        self.kind = kind
        self.rows = rows
    }

    /// How many pixels across it is: its longest row.
    public var width: Int { rows.map(\.count).max() ?? 0 }
    /// How many pixels down it is.
    public var height: Int { rows.count }

    /// Every pixel with ink in it, row by row.
    public var pixels: [Pixel] {
        rows.enumerated().flatMap { y, row in
            row.enumerated().compactMap { x, character in
                character == Self.ink ? Pixel(x: x, y: y) : nil
            }
        }
    }
}

/// `PUT /v1/sessions/{id}/avatar`: the avatar the character wears from now
/// on, for every front end, by its id. `nil`, said as `null`, goes back to
/// the one the agents file gives it, if any.
public struct AvatarChoiceRequest: Codable, Equatable, Sendable {
    public var avatar: String?

    public init(avatar: String?) { self.avatar = avatar }

    enum CodingKeys: String, CodingKey {
        case avatar
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        avatar = try container.decodeIfPresent(String.self, forKey: .avatar)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // Said even when it is null, which goes back to the agents file's.
        try container.encode(avatar, forKey: .avatar)
    }
}

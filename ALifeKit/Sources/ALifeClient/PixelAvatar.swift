import Foundation

/// A little picture a character could wear as its face: a robot or a
/// monster in black-and-white pixel art, one ink on a clear background, so
/// it is as clear on an e-ink or OLED screen, such as the Light Phone's, as
/// it is in the app. Each is a square grid of `side` by `side` pixels,
/// written as rows of `ink` and `blank`, top to bottom, so any front end
/// can draw it at any size, as crisp squares.
///
/// For now there's only the gallery of them to look through: a character
/// doesn't wear one yet, and picking one keeps it nowhere.
public struct PixelAvatar: Identifiable, Hashable, Sendable {
    /// Whether it is a robot or a monster.
    public enum Kind: String, CaseIterable, Sendable {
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

    /// Its name, short and its own: "Bolt", "Fang".
    public let name: String
    public let kind: Kind
    /// The grid, top row first, each row `side` pixels of `ink` and `blank`.
    public let rows: [String]

    public var id: String { name }

    /// How many pixels each avatar is across and down.
    public static let side = 12
    /// A pixel with ink in it.
    public static let ink: Character = "#"
    /// A clear pixel.
    public static let blank: Character = "."

    public init(name: String, kind: Kind, rows: [String]) {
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

    /// Every avatar, the robots first and then the monsters.
    public static let all: [PixelAvatar] = robots + monsters

    /// The avatars of one kind, in the order they are shown.
    public static func all(_ kind: Kind) -> [PixelAvatar] {
        all.filter { $0.kind == kind }
    }

    /// The avatar called `name`, whatever its case, if there is one.
    public static func named(_ name: String) -> PixelAvatar? {
        all.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }
}

extension PixelAvatar {
    /// The robots: antennas, square heads, visors and bolts.
    public static let robots: [PixelAvatar] = [
        // A ball on its antenna, square eyes and bolts for ears.
        PixelAvatar(name: "Bolt", kind: .robot, rows: [
            "....####....",
            "....####....",
            ".....##.....",
            ".##########.",
            ".#........#.",
            ".#.##..##.#.",
            "##.##..##.##",
            "##........##",
            ".#.######.#.",
            ".#........#.",
            ".##########.",
            "....####....",
        ]),
        // A crown of cogs, round eyes and a neck on a plate.
        PixelAvatar(name: "Gearhead", kind: .robot, rows: [
            ".#..#..#..#.",
            "############",
            "#..........#",
            "#.###..###.#",
            "#.#.#..#.#.#",
            "#.###..###.#",
            "#..........#",
            "#..######..#",
            "#..........#",
            "############",
            "...##..##...",
            "..########..",
        ]),
        // A domed helmet with a slit of a visor.
        PixelAvatar(name: "Sentry", kind: .robot, rows: [
            "...######...",
            ".##......##.",
            "#..........#",
            "############",
            "##........##",
            "############",
            "#..........#",
            "#..........#",
            "#...####...#",
            "#..........#",
            ".##########.",
            "...##..##...",
        ]),
        // A telly of a head with two aerials, winking.
        PixelAvatar(name: "Blinky", kind: .robot, rows: [
            "#..........#",
            ".#........#.",
            "..#......#..",
            "############",
            "#..........#",
            "#.##.......#",
            "#.##...###.#",
            "#..........#",
            "#..#....#..#",
            "#...####...#",
            "#..........#",
            "############",
        ]),
        // Riveted at the corners, with a grille for a mouth.
        PixelAvatar(name: "Rivet", kind: .robot, rows: [
            "############",
            "#.#......#.#",
            "#..........#",
            "#..##..##..#",
            "#..##..##..#",
            "#..........#",
            "#.########.#",
            "#.#.#..#.#.#",
            "#.########.#",
            "#.#......#.#",
            "############",
            "..##....##..",
        ]),
        // A funnel for a hat and a nose like a rivet.
        PixelAvatar(name: "Tin", kind: .robot, rows: [
            ".....##.....",
            "....####....",
            "...######...",
            ".##########.",
            ".#........#.",
            ".#.##..##.#.",
            ".#........#.",
            ".#...##...#.",
            ".#..####..#.",
            ".#........#.",
            ".##########.",
            "....####....",
        ]),
        // Two zigzags of antenna and a zigzag of a grin.
        PixelAvatar(name: "Sparky", kind: .robot, rows: [
            ".#........#.",
            "..#......#..",
            ".#........#.",
            "..#......#..",
            "############",
            "#..........#",
            "#.###..###.#",
            "#..........#",
            "#.#..##..#.#",
            "#..##..##..#",
            "#..........#",
            "############",
        ]),
        // A little one on tracks, with a camera for an eye.
        PixelAvatar(name: "Chip", kind: .robot, rows: [
            "....####....",
            "...#....#...",
            "...#.##.#...",
            "...#....#...",
            "....####....",
            ".....##.....",
            "..########..",
            "#.#......#.#",
            "..#.#..#.#..",
            "..########..",
            ".##########.",
            ".#.#.##.#.#.",
        ]),
    ]

    /// The monsters: horns, tentacles, one eye and teeth.
    public static let monsters: [PixelAvatar] = [
        // Pointed ears and two fangs.
        PixelAvatar(name: "Fang", kind: .monster, rows: [
            "#..........#",
            "##........##",
            ".##########.",
            ".#........#.",
            ".#.##..##.#.",
            ".#.##..##.#.",
            ".#........#.",
            ".#.######.#.",
            ".#.#....#.#.",
            ".#........#.",
            "..########..",
            "...#....#...",
        ]),
        // A round grub with feelers and a big grin.
        PixelAvatar(name: "Grub", kind: .monster, rows: [
            "..#......#..",
            "...#....#...",
            "...######...",
            "..#......#..",
            ".#..#..#..#.",
            ".#........#.",
            "#..........#",
            "#.#......#.#",
            "#..######..#",
            "#..........#",
            ".#........#.",
            "..########..",
        ]),
        // One great eye.
        PixelAvatar(name: "Peeper", kind: .monster, rows: [
            "...######...",
            "..#......#..",
            ".#..####..#.",
            "#..#....#..#",
            "#..#.##.#..#",
            "#..#.##.#..#",
            "#..#....#..#",
            "#...####...#",
            "#..........#",
            "#..######..#",
            ".#........#.",
            "..########..",
        ]),
        // All ink, with tentacles curling underneath.
        PixelAvatar(name: "Inky", kind: .monster, rows: [
            "...######...",
            "..########..",
            ".##########.",
            ".##..##..##.",
            ".##..##..##.",
            ".##########.",
            ".##########.",
            "#.#.#..#.#.#",
            "#.#.#..#.#.#",
            ".#.#....#.#.",
            ".#..#..#..#.",
            "#..#....#..#",
        ]),
        // A dripping blob of slime.
        PixelAvatar(name: "Gloop", kind: .monster, rows: [
            "....####....",
            "..########..",
            ".##########.",
            "###..##..###",
            "###..##..###",
            "############",
            "###......###",
            "####....####",
            "############",
            "##.#####.###",
            ".#..##...#..",
            "....#.......",
        ]),
        // Horns, a frown and tusks.
        PixelAvatar(name: "Grumble", kind: .monster, rows: [
            ".#........#.",
            ".##......##.",
            "..########..",
            ".#........#.",
            ".#.#....#.#.",
            ".#..#..#..#.",
            ".#.##..##.#.",
            ".#........#.",
            ".#.#....#.#.",
            ".#.######.#.",
            ".#........#.",
            "..########..",
        ]),
        // Spikes all round and a jagged mouth.
        PixelAvatar(name: "Spike", kind: .monster, rows: [
            ".#...##...#.",
            "..#.####.#..",
            "..########..",
            "##........##",
            ".#.##..##.#.",
            "##.##..##.##",
            ".#........#.",
            "##.#.##.#.##",
            ".#........#.",
            "##........##",
            "..########..",
            "..#.#..#.#..",
        ]),
        // A ghost with a wavy hem, saying "Oo".
        PixelAvatar(name: "Boo", kind: .monster, rows: [
            "...######...",
            "..#......#..",
            ".#........#.",
            ".#.##..##.#.",
            ".#.##..##.#.",
            ".#........#.",
            ".#...##...#.",
            ".#...##...#.",
            ".#........#.",
            ".#........#.",
            ".#.#.##.#.#.",
            ".##.#..#.##.",
        ]),
    ]
}

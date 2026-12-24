import ALifeAPI
import Foundation

/// The avatars a character can wear: eight robots and eight monsters, each
/// a 12 by 12 grid of ink and blank. The server keeps them, and they are
/// kept here only: `GET /v1/avatars` hands them to every front end, which
/// draws them itself, so there's no copy anywhere else to drift.
///
/// A character wears one by its id, which never changes: the agents file's
/// `avatar` and the avatar picker name it by that. An id the catalogue
/// doesn't have is ignored, with a warning in the log.
enum AvatarCatalogue {
    /// Every avatar, the robots first and then the monsters.
    static let all: [Avatar] = robots + monsters

    /// The avatar with `id`, if there is one.
    static func avatar(_ id: String) -> Avatar? {
        all.first { $0.id == id }
    }

    /// Every avatar's id, in order, to say which there are.
    static var ids: String {
        all.map(\.id).joined(separator: ", ")
    }

    /// What is wrong with `avatars`, if anything, as the front ends would
    /// find it: an id that isn't short and lowercase, or that two share; a
    /// blank name; or a grid that isn't `Avatar.side` rows of `Avatar.side`
    /// pixels of ink and blank. Empty when they are all right.
    static func problems(in avatars: [Avatar] = AvatarCatalogue.all) -> [String] {
        var problems: [String] = []
        var seen: Set<String> = []
        let allowed: Set<Swift.Character> = [Avatar.ink, Avatar.blank]
        for avatar in avatars {
            let isSlug = !avatar.id.isEmpty && avatar.id.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
            if !isSlug {
                problems.append("\"\(avatar.id)\" isn't an avatar's id: it has only lowercase letters, digits and hyphens.")
            }
            if !seen.insert(avatar.id).inserted {
                problems.append("\"\(avatar.id)\" is the id of two avatars.")
            }
            if avatar.name.trimmingCharacters(in: .whitespaces).isEmpty {
                problems.append("\(avatar.id) has no name.")
            }
            if avatar.rows.count != Avatar.side {
                problems.append("\(avatar.id) has \(avatar.rows.count) rows, not \(Avatar.side).")
            }
            for (y, row) in avatar.rows.enumerated() {
                if row.count != Avatar.side {
                    problems.append("\(avatar.id)'s row \(y) is \(row.count) pixels wide, not \(Avatar.side).")
                }
                if !Set(row).isSubset(of: allowed) {
                    problems.append("\(avatar.id)'s row \(y) has more than \(Avatar.ink) and \(Avatar.blank) in it.")
                }
            }
        }
        return problems
    }
}

extension AvatarCatalogue {
    /// The robots: antennas, square heads, visors and bolts.
    static let robots: [Avatar] = [
        // A ball on its antenna, square eyes and bolts for ears.
        Avatar(id: "bolt", name: "Bolt", kind: .robot, rows: [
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
        Avatar(id: "gearhead", name: "Gearhead", kind: .robot, rows: [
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
        Avatar(id: "sentry", name: "Sentry", kind: .robot, rows: [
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
        Avatar(id: "blinky", name: "Blinky", kind: .robot, rows: [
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
        Avatar(id: "rivet", name: "Rivet", kind: .robot, rows: [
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
        Avatar(id: "tin", name: "Tin", kind: .robot, rows: [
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
        Avatar(id: "sparky", name: "Sparky", kind: .robot, rows: [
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
        Avatar(id: "chip", name: "Chip", kind: .robot, rows: [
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
    static let monsters: [Avatar] = [
        // Pointed ears and two fangs.
        Avatar(id: "fang", name: "Fang", kind: .monster, rows: [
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
        Avatar(id: "grub", name: "Grub", kind: .monster, rows: [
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
        Avatar(id: "peeper", name: "Peeper", kind: .monster, rows: [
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
        Avatar(id: "inky", name: "Inky", kind: .monster, rows: [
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
        Avatar(id: "gloop", name: "Gloop", kind: .monster, rows: [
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
        Avatar(id: "grumble", name: "Grumble", kind: .monster, rows: [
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
        Avatar(id: "spike", name: "Spike", kind: .monster, rows: [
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
        Avatar(id: "boo", name: "Boo", kind: .monster, rows: [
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

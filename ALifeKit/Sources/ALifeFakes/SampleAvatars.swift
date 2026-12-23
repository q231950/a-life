import ALifeAPI

/// A few avatars, as the server would send them in `GET /v1/avatars`, for
/// tests and previews only: two robots and two monsters. The server keeps
/// the real ones (its `AvatarCatalogue`); the front ends draw whatever it
/// sends, so these are only something to draw where there's no server.
public enum SampleAvatars {
    public static let all: [Avatar] = [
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

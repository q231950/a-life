/// A cell on the world's floor plan.
struct Tile: Hashable, Sendable {
    var x: Int
    var z: Int
}

/// The walkable floor plan of the world and A* pathfinding over it.
///
/// Pure Swift on purpose: no RealityKit in here, so it can be unit tested
/// and later swapped for RealityKit's navigation mesh without touching it.
struct TileGrid: Sendable {
    /// A wall between two tiles side by side, such as a cafe's, which
    /// nobody walks through, though both tiles may be free.
    struct Wall: Hashable, Sendable {
        let one: Tile
        let other: Tile

        /// The wall between `a` and `b`, whichever way round they are.
        init(_ a: Tile, _ b: Tile) {
            if (a.x, a.z) < (b.x, b.z) {
                one = a
                other = b
            } else {
                one = b
                other = a
            }
        }
    }

    let width: Int
    let depth: Int
    private(set) var blocked: Set<Tile> = []
    private(set) var walls: Set<Wall> = []
    /// Free tiles under a roof, such as a cafe's aisle: you can walk on
    /// them, but the animals keep out.
    private(set) var indoors: Set<Tile> = []

    init(width: Int, depth: Int) {
        self.width = width
        self.depth = depth
    }

    var allTiles: [Tile] {
        (0..<depth).flatMap { z in (0..<width).map { x in Tile(x: x, z: z) } }
    }

    func contains(_ tile: Tile) -> Bool {
        (0..<width).contains(tile.x) && (0..<depth).contains(tile.z)
    }

    func isWalkable(_ tile: Tile) -> Bool {
        contains(tile) && !blocked.contains(tile)
    }

    /// Whether `tile` is free and out of doors, for the animals to go to.
    func isOpenAir(_ tile: Tile) -> Bool {
        isWalkable(tile) && !indoors.contains(tile)
    }

    mutating func block(_ tile: Tile) {
        blocked.insert(tile)
    }

    /// Walls `room` in: a wall between each of its tiles and each tile
    /// beside it that isn't in it, but for the `doors`, and its tiles
    /// indoors.
    mutating func wallIn(_ room: Set<Tile>, doors: Set<Wall>) {
        for tile in room {
            indoors.insert(tile)
            for (dx, dz) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let beside = Tile(x: tile.x + dx, z: tile.z + dz)
                let wall = Wall(tile, beside)
                if !room.contains(beside), !doors.contains(wall) {
                    walls.insert(wall)
                }
            }
        }
    }

    /// Up to eight neighbours with their step cost. A diagonal step is only
    /// allowed when both straight tiles next to it are free, and no wall
    /// stands between them and either end, so nobody cuts a corner through
    /// a wall.
    func neighbours(of tile: Tile) -> [(tile: Tile, cost: Double)] {
        var result: [(tile: Tile, cost: Double)] = []
        for dz in -1...1 {
            for dx in -1...1 where dx != 0 || dz != 0 {
                let next = Tile(x: tile.x + dx, z: tile.z + dz)
                guard isWalkable(next) else { continue }
                if dx != 0 && dz != 0 {
                    let across = Tile(x: tile.x + dx, z: tile.z)
                    let along = Tile(x: tile.x, z: tile.z + dz)
                    guard isWalkable(across), isWalkable(along),
                          walls.isEmpty || !(walls.contains(Wall(tile, across)) || walls.contains(Wall(tile, along))
                              || walls.contains(Wall(across, next)) || walls.contains(Wall(along, next)))
                    else { continue }
                    result.append((tile: next, cost: 2.0.squareRoot()))
                } else {
                    guard !walls.contains(Wall(tile, next)) else { continue }
                    result.append((tile: next, cost: 1.0))
                }
            }
        }
        return result
    }

    /// A* from `start` to `goal`.
    ///
    /// - Returns: The tiles to walk through, excluding `start` and including
    ///   `goal`. `nil` if the goal can't be reached, an empty array if
    ///   `start == goal` (the same contract as RealityKit's `computePath`).
    func path(from start: Tile, to goal: Tile) -> [Tile]? {
        guard isWalkable(goal) else { return nil }
        if start == goal { return [] }

        var open = OpenTiles()
        var cameFrom: [Tile: Tile] = [:]
        var costSoFar: [Tile: Double] = [start: 0]
        open.push(start, cost: 0, remaining: heuristic(start, goal))

        while let entry = open.pop() {
            let current = entry.tile
            if current == goal {
                return reconstruct(cameFrom, to: goal)
            }
            // A tile reached again more cheaply since is in the queue twice:
            // the dearer one is out of date.
            let costHere = costSoFar[current, default: .infinity]
            guard entry.cost <= costHere else { continue }

            for (next, stepCost) in neighbours(of: current) {
                let cost = costHere + stepCost
                if cost < costSoFar[next, default: .infinity] {
                    cameFrom[next] = current
                    costSoFar[next] = cost
                    open.push(next, cost: cost, remaining: heuristic(next, goal))
                }
            }
        }
        return nil
    }

    /// Octile distance: exact for an empty 8-connected grid, so A* stays optimal.
    private func heuristic(_ a: Tile, _ b: Tile) -> Double {
        let dx = Double(abs(a.x - b.x))
        let dz = Double(abs(a.z - b.z))
        return max(dx, dz) + (2.0.squareRoot() - 1) * min(dx, dz)
    }

    private func reconstruct(_ cameFrom: [Tile: Tile], to goal: Tile) -> [Tile] {
        var path = [goal]
        var current = goal
        while let previous = cameFrom[current], cameFrom[previous] != nil {
            path.append(previous)
            current = previous
        }
        return path.reversed()
    }
}

/// The tiles A* has still to look at, the most promising first: a binary
/// heap, so that finding the next one stays quick however far the search
/// spreads, as it does across the whole lot for an animal off somewhere
/// it can't reach.
private struct OpenTiles {
    struct Entry {
        let tile: Tile
        /// The cost of getting to it.
        let cost: Double
        /// The estimate of what is left from it to the goal.
        let remaining: Double

        var estimate: Double { cost + remaining }

        /// Whether it is to be looked at before `other`: the lower estimate
        /// first and, between two the same, the one nearer the goal, so that
        /// on open grass the search heads straight for it.
        func comesBefore(_ other: Entry) -> Bool {
            let mine = estimate, theirs = other.estimate
            return mine < theirs || (mine == theirs && remaining < other.remaining)
        }
    }

    private var heap: [Entry] = []

    mutating func push(_ tile: Tile, cost: Double, remaining: Double) {
        heap.append(Entry(tile: tile, cost: cost, remaining: remaining))
        var child = heap.count - 1
        while child > 0 {
            let parent = (child - 1) / 2
            guard heap[child].comesBefore(heap[parent]) else { break }
            heap.swapAt(child, parent)
            child = parent
        }
    }

    /// Takes the most promising tile out, or `nil` if there are none left.
    mutating func pop() -> Entry? {
        guard let first = heap.first else { return nil }
        let last = heap.removeLast()
        if !heap.isEmpty {
            heap[0] = last
            var parent = 0
            while true {
                let left = 2 * parent + 1, right = left + 1
                var best = parent
                if left < heap.count, heap[left].comesBefore(heap[best]) { best = left }
                if right < heap.count, heap[right].comesBefore(heap[best]) { best = right }
                guard best != parent else { break }
                heap.swapAt(parent, best)
                parent = best
            }
        }
        return first
    }
}

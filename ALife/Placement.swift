import ALifeClient
import Foundation
import Observation

/// A building you are choosing a spot for: what it is, what it is to be
/// called, the tiles it would stand on, and what would move aside for it,
/// worked out on the lot as it is (see `MakeRoom`).
struct Placement: Equatable {
    let building: LotItem.Building
    /// What you called it; empty for the kind's own name.
    var name = ""
    var area: LotArea
    /// What moves aside if it goes on `area`, or `nil` if it can't go there.
    var arrangement: LotArrangement?

    /// The name shown over its hologram: what you called it, or the kind's.
    var shownName: String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? LotSuggestion(.building(building)).title : name
    }

    /// Works out again what moves aside, on `lot` as it is now.
    mutating func rearrange(on lot: Lot) {
        arrangement = MakeRoom.arrangement(for: area, on: lot)
    }

    /// What moves aside, as a sentence, such as "Rose bed and Shed will
    /// move aside.", or what is wrong with the spot.
    func whatMoves(on lot: Lot) -> String {
        guard let arrangement else {
            return "It can't go here: keep it off the office, the path round it, the blueprints and the edge of the lot."
        }
        let names = lot.items.filter { arrangement.moves[$0.id] != nil }.map(\.name)
        guard !names.isEmpty else { return "Nothing is in the way." }
        let list = ListFormatter.localizedString(byJoining: names)
        return "\(list) will move aside."
    }

    /// The request that puts it down as a blueprint, if it can go there.
    var request: DrawBlueprintRequest? {
        guard let arrangement else { return nil }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return DrawBlueprintRequest(kind: building.rawValue, name: name.isEmpty ? nil : name, area: arrangement.area, moves: arrangement.moves)
    }
}

/// Choosing where the Builder builds: the building being placed, if any,
/// shared by the Builder's conversation, where you pick it and say where it
/// goes, and the lot, where you drag its hologram about.
@MainActor
@Observable
final class Placing {
    /// The building being placed, if any.
    private(set) var placement: Placement?
    /// A building just picked, for the lot to find a first spot for (see
    /// `begin(_:at:on:)`).
    private(set) var requested: LotItem.Building?
    /// What went wrong with the last try at putting it down, if anything.
    private(set) var problem: String?
    /// Whether it is on its way to the server.
    private(set) var isSending = false
    /// The blueprint just put down, until the lot comes back with it, so
    /// the hologram doesn't blink out in between.
    private var awaiting: String?

    /// Starts placing `building`: the lot finds it a first spot.
    func request(_ building: LotItem.Building) {
        problem = nil
        requested = building
    }

    /// Places `building` on `area` to start with.
    func begin(_ building: LotItem.Building, at area: LotArea, on lot: Lot) {
        requested = nil
        problem = nil
        isSending = false
        awaiting = nil
        var placement = Placement(building: building, area: area)
        placement.rearrange(on: lot)
        self.placement = placement
    }

    /// Moves it to `x` and `y`, its top left tile, as far as the lot goes.
    func move(x: Int, y: Int, on lot: Lot) {
        guard let area = placement?.area else { return }
        place(on: LotArea(x: x, y: y, width: area.width, depth: area.depth), on: lot)
    }

    /// Moves it so that it is centred on `x` and `y`.
    func move(centredOn x: Int, _ y: Int, on lot: Lot) {
        guard let area = placement?.area else { return }
        move(x: x - area.width / 2, y: y - area.depth / 2, on: lot)
    }

    /// Moves it by `dx` and `dy` tiles.
    func nudge(dx: Int, dy: Int, on lot: Lot) {
        guard let area = placement?.area else { return }
        move(x: area.x + dx, y: area.y + dy, on: lot)
    }

    /// Makes it `width` by `depth` tiles, keeping its top left tile.
    func resize(width: Int, depth: Int, on lot: Lot) {
        guard let area = placement?.area else { return }
        let sides = 1...LotPlan.largestSide
        place(on: LotArea(x: area.x, y: area.y, width: width.clamped(to: sides), depth: depth.clamped(to: sides)), on: lot)
    }

    /// Turns it a quarter round, swapping its width and depth about its middle.
    func turn(on lot: Lot) {
        guard let area = placement?.area else { return }
        place(on: LotArea(
            x: area.x + (area.width - area.depth) / 2,
            y: area.y + (area.depth - area.width) / 2,
            width: area.depth,
            depth: area.width
        ), on: lot)
    }

    func rename(_ name: String) {
        placement?.name = name
    }

    /// Works out again what moves aside, now that the lot has changed, or
    /// lets the hologram go once the blueprint it became is on the lot.
    func rearrange(on lot: Lot) {
        if let awaiting {
            if lot.blueprints.contains(where: { $0.id == awaiting }) { finish() }
            return
        }
        placement?.rearrange(on: lot)
    }

    /// Stops placing, and everything slides back home.
    func cancel() {
        finish()
        requested = nil
        problem = nil
    }

    /// Puts it down as a blueprint, for the Builder to build exactly there.
    /// If the lot changed meanwhile, it says so and works out again what
    /// moves aside, for you to have another look.
    func build(with server: ServerConnection) async {
        guard let request = placement?.request, !isSending, awaiting == nil else { return }
        isSending = true
        problem = nil
        do {
            let blueprint = try await server.drawBlueprint(request)
            awaiting = blueprint.id
            if server.lot.blueprints.contains(where: { $0.id == blueprint.id }) {
                finish()
            } else {
                // In case the lot is slow to come back with it.
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(3))
                    if self?.awaiting == blueprint.id { self?.finish() }
                }
            }
        } catch {
            isSending = false
            if ServerConnection.isConflict(error) {
                problem = "The lot changed; have another look."
                placement?.rearrange(on: server.lot)
            } else {
                problem = error.localizedDescription
            }
        }
    }

    /// Whether it can be put down now.
    var canBuild: Bool {
        placement?.arrangement != nil && !isSending && awaiting == nil
    }

    private func place(on area: LotArea, on lot: Lot) {
        guard var placement else { return }
        let area = LotArea(
            x: area.x.clamped(to: 0...(LotPlan.width - area.width)),
            y: area.y.clamped(to: 0...(LotPlan.depth - area.depth)),
            width: area.width,
            depth: area.depth
        )
        guard area != placement.area, awaiting == nil else { return }
        placement.area = area
        placement.rearrange(on: lot)
        self.placement = placement
        problem = nil
    }

    private func finish() {
        placement = nil
        awaiting = nil
        isSending = false
    }
}

private extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}

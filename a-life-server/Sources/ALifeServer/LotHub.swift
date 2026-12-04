import ALifeAPI
import Foundation

/// What is on the lot, the blueprints on it, and the clients following it.
///
/// The characters build and plant by writing files in the lot's
/// `buildings/` and `garden/`, so the hub looks at them every so often (see
/// `LotSurvey`). Each time something on the lot changes, the whole lot goes
/// out to every open stream, with the next revision, and `lot.md` in the
/// lot is brought up to date for the helpers to read. The first look is
/// revision 1, so a client can tell the lot it is sent from not having
/// heard yet.
///
/// It keeps the blueprints too, the buildings you have chosen a spot for,
/// in `blueprintsFile` so they outlast a restart, until each is built or
/// torn up.
actor LotHub {
    /// The lot's directory, or `nil` for a lot that stays empty.
    let directory: URL?
    /// Where the blueprints are kept between starts, if anywhere.
    let blueprintsFile: URL?
    private(set) var lot = Lot()
    private(set) var blueprints: [Blueprint]
    private var streams: [UUID: AsyncStream<Lot>.Continuation] = [:]
    private var watching: Task<Void, Never>?
    private var hasSurveyed = false

    init(directory: URL?, blueprintsFile: URL? = nil) {
        self.directory = directory
        self.blueprintsFile = blueprintsFile
        blueprints = blueprintsFile.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([Blueprint].self, from: $0) } ?? []
    }

    /// Looks at the lot again, and tells the clients if anything on it
    /// changed. A blueprint whose building now stands on it is done with.
    func survey() {
        guard let directory else { return }
        let found = LotSurvey.survey(LotSurvey.entries(in: directory), blueprints: blueprints)
        if !found.built.isEmpty {
            blueprints.removeAll { found.built.contains($0.id) }
            saveBlueprints()
        }
        if !hasSurveyed || found.items != lot.items || found.problems != lot.problems || blueprints != lot.blueprints {
            hasSurveyed = true
            lot = Lot(revision: lot.revision + 1, items: found.items, problems: found.problems, blueprints: blueprints)
            for stream in streams.values {
                stream.yield(lot)
            }
        }
        writeReport(in: directory)
    }

    // MARK: Blueprints

    /// Why a blueprint can't be put down or torn up.
    enum Refusal: Error, Equatable, CustomStringConvertible {
        /// It can't go there, or the lot has changed since the front end
        /// worked out what moves: it should have another look.
        case conflict(String)
        /// There's no such blueprint.
        case notFound(String)
        /// There's no lot to build on.
        case noLot

        var description: String {
            switch self {
            case .conflict(let reason), .notFound(let reason): reason
            case .noLot: "This server has no lot to build on."
            }
        }
    }

    /// Keeps `request.area` for a new building: works out what is in the
    /// way on the lot as it is now, and if that is what the front end
    /// showed, moves it aside, keeps the blueprint and sends the lot out.
    /// Throws `Refusal.conflict`, changing nothing, if it can't go there or
    /// the lot has changed.
    func draw(_ request: DrawBlueprintRequest) throws -> Blueprint {
        guard let directory else { throw Refusal.noLot }
        let kind = request.kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !kind.isEmpty else { throw Refusal.conflict("A blueprint needs a kind, such as restaurant or house.") }
        survey() // the lot as it is right now
        guard let arrangement = MakeRoom.arrangement(for: request.area, on: lot) else {
            throw Refusal.conflict("It can't go at \(LotSurvey.describe(request.area)): that is on the office, a blueprint or off the lot, or there's no room to push what's there aside.")
        }
        guard arrangement.moves == request.moves else {
            throw Refusal.conflict("The lot changed while you were placing it; have another look.")
        }
        for (id, area) in arrangement.moves.sorted(by: { $0.key < $1.key }) {
            do {
                try LotFiles.move(id, to: area, in: directory)
            } catch {
                throw Refusal.conflict("\(id) couldn't be moved aside: \(error)")
            }
        }

        let name = request.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let taken = LotFiles.buildingFiles(in: directory).union(blueprints.map { $0.file.lowercased() })
        let blueprint = Blueprint(
            id: UUID().uuidString,
            kind: kind,
            name: name.isEmpty ? Self.title(for: kind) : name,
            file: LotFiles.freeFile(named: name.isEmpty ? nil : name, kind: kind, taken: taken),
            area: arrangement.area
        )
        blueprints.append(blueprint)
        saveBlueprints()
        survey()
        return blueprint
    }

    /// Tears up the blueprint `id`, so its tiles are free again. What was
    /// pushed aside for it stays where it went.
    func tearUp(_ id: String) throws -> Blueprint {
        guard let blueprint = blueprints.first(where: { $0.id == id }) else {
            throw Refusal.notFound("There's no such blueprint. It may have been built or torn up already.")
        }
        blueprints.removeAll { $0.id == id }
        saveBlueprints()
        survey()
        return blueprint
    }

    /// `Restaurant` for a restaurant, as a blueprint without a name is called.
    private static func title(for kind: String) -> String {
        kind.prefix(1).uppercased() + kind.dropFirst()
    }

    /// Writes the blueprints to `blueprintsFile`, if there is one.
    private func saveBlueprints() {
        guard let blueprintsFile else { return }
        try? FileManager.default.createDirectory(at: blueprintsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(blueprints).write(to: blueprintsFile, options: .atomic)
    }

    // MARK: Following the lot

    /// Surveys the lot every `interval` until `stop()`.
    func watch(every interval: Duration) {
        watching?.cancel()
        watching = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                await self?.survey()
            }
        }
    }

    /// A stream of the lot as it is now, then as it is after each change.
    func subscribe() -> AsyncStream<Lot> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Lot>.makeStream()
        continuation.yield(lot)
        streams[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.forget(id) }
        }
        return stream
    }

    /// Stops watching the lot and ends the open streams.
    func stop() {
        watching?.cancel()
        watching = nil
        for stream in streams.values {
            stream.finish()
        }
        streams = [:]
    }

    /// Writes `lot.md`, unless it says that already.
    private func writeReport(in directory: URL) {
        let file = directory.appendingPathComponent(LotSurvey.reportName)
        let report = LotSurvey.report(lot)
        guard (try? String(contentsOf: file, encoding: .utf8)) != report else { return }
        try? report.write(to: file, atomically: true, encoding: .utf8)
    }

    private func forget(_ id: UUID) {
        streams[id] = nil
    }
}

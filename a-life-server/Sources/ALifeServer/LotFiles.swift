import ALifeAPI
import Foundation

/// What the server itself changes in the lot's files, rather than a
/// character's helper: moving what is pushed aside for a blueprint, and
/// choosing the file a blueprint's building is to be written in.
enum LotFiles {
    /// Moves the building or bed in the file `id`, such as
    /// `garden/roses.md`, to `area`'s top left tile, by rewriting only the
    /// `x:` and `y:` lines at its top. Its modification date stays as it was,
    /// so it keeps its place as there first (see `LotSurvey.survey`).
    static func move(_ id: String, to area: LotArea, in directory: URL) throws {
        let file = directory.appendingPathComponent(id)
        let manager = FileManager.default
        let modified = try manager.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        let text = try String(contentsOf: file, encoding: .utf8)
        guard let moved = moving(text, to: area) else {
            throw LotSurvey.Problem("\(id) doesn't start with the lines that say where it stands, so it can't be moved.")
        }
        try moved.write(to: file, atomically: true, encoding: .utf8)
        if let modified {
            try manager.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
        }
    }

    /// `text` with the `x:` and `y:` lines at its top saying `area`'s top
    /// left tile, and everything else as it was, or `nil` if it doesn't
    /// start with them.
    static func moving(_ text: String, to area: LotArea) -> String? {
        var lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) == "---",
              let end = lines.indices.dropFirst().first(where: { lines[$0].trimmingCharacters(in: .whitespacesAndNewlines) == "---" }) else { return nil }
        var found: Set<String> = []
        for index in 1..<end {
            let line = lines[index]
            let key = line.split(separator: ":", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            guard line.contains(":"), !line.hasPrefix(" "), !line.hasPrefix("\t"), key == "x" || key == "y" else { continue }
            let ending = line.hasSuffix("\r") ? "\r" : ""
            lines[index] = "\(key): \(key == "x" ? area.x : area.y)\(ending)"
            found.insert(key)
        }
        guard found == ["x", "y"] else { return nil }
        return lines.joined(separator: "\n")
    }

    /// A file in `buildings/` for a building called `name`, or of `kind` if
    /// it has no name, that isn't `taken`: `buildings/luigis.md`, or
    /// `buildings/restaurant-2.md` if there is a `buildings/restaurant.md`.
    static func freeFile(named name: String?, kind: String, taken: Set<String>) -> String {
        let base = slug(name ?? "").isEmpty ? (slug(kind).isEmpty ? "building" : slug(kind)) : slug(name ?? "")
        var file = "buildings/\(base).md"
        var number = 2
        while taken.contains(file.lowercased()) {
            file = "buildings/\(base)-\(number).md"
            number += 1
        }
        return file
    }

    /// `Luigi's Pizzeria` as `luigis-pizzeria`: lowercase letters and
    /// digits, with a hyphen between words.
    static func slug(_ text: String) -> String {
        let words = text.lowercased()
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\u{2019}", with: "")
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        return words.joined(separator: "-")
    }

    /// The Markdown files in the lot's `buildings/`, as `buildings/<name>`,
    /// in lowercase.
    static func buildingFiles(in directory: URL) -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("buildings").path)) ?? []
        return Set(names.map { "buildings/\($0)".lowercased() })
    }

    // MARK: Telling the Builder

    /// What the Builder is told when a blueprint is put down, as if you had
    /// said it.
    static func request(for blueprint: Blueprint) -> String {
        let area = blueprint.area
        let called = blueprint.name.isEmpty ? "" : " called \(blueprint.name)"
        return "Build \(article(for: blueprint.kind)) \(blueprint.kind)\(called) on its blueprint: \(blueprint.file), "
            + "at \(LotSurvey.describe(area)) (\(area.width) by \(area.depth)). Build it exactly there."
    }

    /// What the Builder is told when a blueprint is torn up.
    static func tornUp(_ blueprint: Blueprint) -> String {
        "The blueprint for \(blueprint.name.isEmpty ? "the \(blueprint.kind)" : blueprint.name) was torn up: don't build it."
    }

    private static func article(for word: String) -> String {
        word.first.map { "aeiou".contains($0) } == true ? "an" : "a"
    }
}

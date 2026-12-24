import Foundation

/// The characters' homes: a folder of its own for each character, named
/// after its id, where it keeps what it wants to remember from one
/// conversation to the next. They're a*life's, not the model provider's, in
/// plain Markdown any model could read and write, so they stay as they are
/// whichever model plays the character.
///
/// ```
/// a-life-homes/<id>/HOME.md               what the home is, for whoever opens it
/// a-life-homes/<id>/memory/MEMORY.md      the index of its memories, a line each
/// a-life-homes/<id>/memory/<memory>.md    a memory each
/// a-life-homes/<id>/notes/                anything else it keeps
/// a-life-homes/.departed/<id>-<day>/      the home of an agent taken away
/// ```
///
/// A home is made when its character's session is, and kept when the
/// server restarts or is updated, and when the character starts over. That
/// of an agent the Team Lead takes away goes to `.departed`. The
/// server only ever writes `HOME.md`'s front matter, and the memories it
/// brings over from before, once, into a home that has none yet: the rest
/// of the home is the character's.
struct AgentHomes: Sendable {
    /// The format of the homes this server makes, as `HOME.md` says, so a
    /// later server can tell an old home and bring it up to date.
    static let format = 1

    /// The folder every character's home is in.
    let directory: URL

    /// Where the homes are: `ALIFE_HOMES_DIR`, or `~/a-life-homes` unless it
    /// is set. It is made when the first home is.
    static func directory(in environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let path = environment["ALIFE_HOMES_DIR"], !path.isEmpty {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("a-life-homes", isDirectory: true)
    }

    /// The folder of the home of the character `id`, whether it is there or not.
    func folder(for id: String) -> URL {
        directory.appendingPathComponent(id, isDirectory: true)
    }

    /// Whether the character `id` has a home yet.
    func hasHome(for id: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder(for: id).path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// The home of `character`, made if it isn't there yet, with its
    /// `HOME.md`, an empty `memory/MEMORY.md` and `notes/`, as of `today`.
    /// One that is there already is left as it is, but for the name in
    /// `HOME.md`, which is brought up to date if the character was renamed,
    /// and anything of the three that is missing, which is made again.
    @discardableResult
    func home(for character: Character, today: Date = Date()) throws -> AgentHome {
        guard Self.isFolderName(character.id) else {
            throw ConfigurationError("\"\(character.id)\" can't be the name of \(character.name)'s home's folder.")
        }
        let home = AgentHome(id: character.id, root: folder(for: character.id))
        let manager = FileManager.default
        try manager.createDirectory(at: home.memory, withIntermediateDirectories: true)
        try manager.createDirectory(at: home.notes, withIntermediateDirectories: true)
        if !manager.fileExists(atPath: home.index.path) {
            try Data().write(to: home.index)
        }
        if !manager.fileExists(atPath: home.about.path) {
            try Self.about(character, made: today).write(to: home.about, atomically: true, encoding: .utf8)
        } else if let text = try? String(contentsOf: home.about, encoding: .utf8),
                  let renamed = Self.naming(text, character.name), renamed != text {
            try renamed.write(to: home.about, atomically: true, encoding: .utf8)
        }
        return home
    }

    /// The ids of the homes no character in `cast` has, such as those of
    /// agents taken out of the agents file by hand, or given a new id, in
    /// order. Folders starting with a dot, and files, aren't homes.
    func unclaimed(by cast: [Character]) -> [String] {
        let ids = Set(cast.map(\.id))
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
        return names.filter { !$0.hasPrefix(".") && !ids.contains($0) && hasHome(for: $0) }.sorted()
    }

    // MARK: Leaving

    /// The folder the homes of the agents taken away go to, which isn't a
    /// home itself.
    var departed: URL { directory.appendingPathComponent(".departed", isDirectory: true) }

    /// Moves the home of the agent `id`, taken away by the Team Lead, to
    /// `.departed/<id>-<day>`, as of `today`, rather than deleting it, so
    /// that an agent added later with the same id, who may be someone else,
    /// starts with an empty home, and the memories are still there to move
    /// back by hand. A second departure on the same day goes to
    /// `<id>-<day>-2`, and so on, rather than over the first. Returns where
    /// the home went, or `nil` if there was none to move.
    @discardableResult
    func depart(_ id: String, today: Date = Date()) throws -> URL? {
        guard Self.isFolderName(id), hasHome(for: id) else { return nil }
        let manager = FileManager.default
        try manager.createDirectory(at: departed, withIntermediateDirectories: true)
        let name = "\(id)-\(Self.day(today))"
        var destination = departed.appendingPathComponent(name, isDirectory: true)
        var count = 1
        while manager.fileExists(atPath: destination.path) {
            count += 1
            destination = departed.appendingPathComponent("\(name)-\(count)", isDirectory: true)
        }
        try manager.moveItem(at: folder(for: id), to: destination)
        return destination
    }

    // MARK: HOME.md

    /// Whether `id` names a folder of its own in the homes' folder, rather
    /// than the folder itself, its parent, a hidden one or one further down.
    /// The agents file only allows ids that do, but the homes don't rely on it.
    static func isFolderName(_ id: String) -> Bool {
        !id.isEmpty && !id.hasPrefix(".") && !id.contains("/") && !id.contains("\\") && !id.contains("\0")
    }

    /// `HOME.md` for a new home of `character`, made on `made`'s day.
    static func about(_ character: Character, made: Date) -> String {
        let name = character.name
        return """
            ---
            id: \(character.id)
            \(nameLine(name))
            format: \(format)
            made: \(day(made))
            ---
            # The \(name)'s home

            What the \(name) keeps from one conversation to the next: its memories in
            memory/, with MEMORY.md as their index, and anything else in notes/.
            a*life gives it to the \(name) whichever model plays it.

            """
    }

    /// `text`, a `HOME.md`, with the `name:` line in its front matter saying
    /// `name`, and everything else as it was; or `nil` if it doesn't start
    /// with front matter, which leaves it as someone wrote it.
    static func naming(_ text: String, _ name: String) -> String? {
        var lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) == "---",
              let end = lines.indices.dropFirst().first(where: { lines[$0].trimmingCharacters(in: .whitespacesAndNewlines) == "---" }) else { return nil }
        let wanted = nameLine(name)
        let key: (String) -> String = { line in line.split(separator: ":", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "" }
        if let index = (1..<end).first(where: { !lines[$0].hasPrefix(" ") && !lines[$0].hasPrefix("\t") && lines[$0].contains(":") && key(lines[$0]) == "name" }) {
            let ending = lines[index].hasSuffix("\r") ? "\r" : ""
            guard lines[index] != wanted + ending else { return text }
            lines[index] = wanted + ending
        } else {
            // After its id, or else at the top.
            let id = (1..<end).first(where: { key(lines[$0]) == "id" })
            let ending = lines[0].hasSuffix("\r") ? "\r" : ""
            lines.insert(wanted + ending, at: (id ?? 0) + 1)
        }
        return lines.joined(separator: "\n")
    }

    /// The `name:` line for `name`, in quotes if YAML would read it as
    /// something else without them.
    private static func nameLine(_ name: String) -> String {
        let plain = name.first.map { $0.isLetter || $0.isNumber } == true
            && name.last != " "
            && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" || $0 == "." || $0 == "'" }
        if plain { return "name: \(name)" }
        let escaped = name
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        return "name: \"\(escaped)\""
    }

    /// `date`'s day where the server is, such as `2026-12-24`.
    private static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

/// One character's home: where it is, and what is where in it. See
/// `AgentHomes`.
struct AgentHome: Equatable, Sendable {
    /// The character's id, which the home is named after.
    let id: String
    /// The home's folder.
    let root: URL

    /// `HOME.md`, which says what the home is and whose.
    var about: URL { root.appendingPathComponent("HOME.md") }
    /// The character's memories, a Markdown file each.
    var memory: URL { root.appendingPathComponent("memory", isDirectory: true) }
    /// `memory/MEMORY.md`, the index of the memories, a line each.
    var index: URL { memory.appendingPathComponent("MEMORY.md") }
    /// Anything else the character keeps, in an order of its own.
    var notes: URL { root.appendingPathComponent("notes", isDirectory: true) }

    /// Whether the home has no memories yet: nothing in `memory/` but an
    /// index with nothing in it, if that, and nothing brought over into it,
    /// as `HOME.md` says. A home that isn't there yet has none. Only such a
    /// home has old memories brought into it, so a memory deleted from a
    /// home doesn't come back.
    var hasNoMemoriesYet: Bool {
        guard broughtOver.isEmpty else { return false }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: memory.path)) ?? []
        guard names.allSatisfy({ $0 == index.lastPathComponent || $0.hasPrefix(".") }) else { return false }
        let text = (try? String(contentsOf: index, encoding: .utf8)) ?? ""
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// What was brought into the home from elsewhere, as `HOME.md`'s
    /// `brought_over` says, such as `claude-code:-home-alife-a-life-lot`.
    var broughtOver: [String] {
        guard let text = try? String(contentsOf: about, encoding: .utf8) else { return [] }
        return Self.broughtOver(in: text)
    }

    /// Adds `source` to `brought_over` in `HOME.md`'s front matter, and
    /// leaves the rest of the file as it is. Throws if `HOME.md` has no
    /// front matter to say it in.
    func recordBroughtOver(_ source: String) throws {
        let text = try String(contentsOf: about, encoding: .utf8)
        guard let recorded = Self.recording(source, broughtOverIn: text) else {
            throw ConfigurationError("\(about.path) doesn't start with front matter, so it can't say what was brought over into the home.")
        }
        if recorded != text {
            try recorded.write(to: about, atomically: true, encoding: .utf8)
        }
    }

    /// What `brought_over` lists in the front matter of `text`, a `HOME.md`.
    static func broughtOver(in text: String) -> [String] {
        let lines = text.components(separatedBy: "\n")
        guard let end = frontMatterEnd(lines),
              let line = lines[1..<end].first(where: { key(of: $0) == "brought_over" }),
              let colon = line.firstIndex(of: ":") else { return [] }
        let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.hasPrefix("["), value.hasSuffix("]") else { return value.isEmpty ? [] : [unquoted(value)] }
        return value.dropFirst().dropLast().split(separator: ",")
            .map { unquoted($0.trimmingCharacters(in: .whitespaces)) }
            .filter { !$0.isEmpty }
    }

    /// `text`, a `HOME.md`, with `source` in the `brought_over` list of its
    /// front matter, which is added at its end if it isn't there yet; or
    /// `nil` if `text` doesn't start with front matter.
    static func recording(_ source: String, broughtOverIn text: String) -> String? {
        var lines = text.components(separatedBy: "\n")
        guard let end = frontMatterEnd(lines) else { return nil }
        var sources = broughtOver(in: text)
        guard !sources.contains(source) else { return text }
        sources.append(source)
        let ending = lines[0].hasSuffix("\r") ? "\r" : ""
        // In quotes, since a plain value with a colon in it isn't read the
        // same way by every YAML reader.
        let line = "brought_over: [" + sources.map(quoted).joined(separator: ", ") + "]" + ending
        if let index = (1..<end).first(where: { key(of: lines[$0]) == "brought_over" }) {
            lines[index] = line
        } else {
            lines.insert(line, at: end)
        }
        return lines.joined(separator: "\n")
    }

    /// The index of the line that ends the front matter `lines` start
    /// with, or `nil` if they don't start with any.
    private static func frontMatterEnd(_ lines: [String]) -> Int? {
        guard lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) == "---" else { return nil }
        return lines.indices.dropFirst().first { lines[$0].trimmingCharacters(in: .whitespacesAndNewlines) == "---" }
    }

    /// The key of a line of front matter at the top level, if it has one.
    private static func key(of line: String) -> String? {
        guard !line.hasPrefix(" "), !line.hasPrefix("\t"), let colon = line.firstIndex(of: ":") else { return nil }
        return line[..<colon].trimmingCharacters(in: .whitespaces)
    }

    /// `value` without the quotes around it, if it has them.
    private static func unquoted(_ value: String) -> String {
        guard value.count >= 2, let first = value.first, first == value.last, first == "\"" || first == "'" else { return value }
        return String(value.dropFirst().dropLast())
    }

    /// `value` in double quotes, which YAML reads as it is.
    private static func quoted(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    // MARK: What the character is told

    /// How many lines of the index the character is shown when its session
    /// starts. The rest are left out, saying so.
    static let shownIndexLines = 200

    /// What the character is told about its home, after its role, whichever
    /// model plays it: where it is, what to keep there and how, and the
    /// index of its memories as it is now, unless `includingIndex` is
    /// `false`. One that can't write, such as a character that only looks
    /// and plans, is told it can read its home but not change it.
    func instructions(includingIndex: Bool = true, canWrite: Bool = true) -> String {
        var parts = [
            """
            # Your home

            You have a home of your own at \(root.path), which nobody else uses, and which is kept when the server restarts or is updated, and whichever conversation you're in. \(canWrite ? "Keep what you want to remember there. Start over and the next conversation starts from what's in it." : "It holds what you remembered in earlier conversations.")
            """,
        ]
        if canWrite {
            parts.append(
                """
                Your memories are in \(memory.path), one Markdown file each, starting with a few lines of YAML (`name`, `description`, `type`: user, feedback, project or reference, and `updated`, the day it was last changed), and listed in \(index.path), a line each, such as `- [Small buildings](small-buildings.md): the person likes them small`. \(includingIndex ? "The index is below, as it was when this conversation started. " : "")Remember what will help in a later conversation: what the person told you about themselves and how they like the work done, and what you learnt that isn't in your workspace. Don't remember what the workspace says already, or what only matters now. Change or delete a memory that has turned out wrong, and keep MEMORY.md up to date with them, and short.

                Keep anything else you'd like to have later in \(notes.path). You can read and write in your home without asking.
                """
            )
        } else {
            parts.append(
                """
                Your memories are in \(memory.path), one Markdown file each, and listed in \(index.path), a line each.\(includingIndex ? " The index is below, as it was when this conversation started." : "") You can read your home without asking, but you only look and plan, so you can't write in it: you can't add a memory or change one. If you learn something worth remembering, tell the person you work for.
                """
            )
        }
        if includingIndex {
            parts.append("## memory/MEMORY.md\n\n" + shownIndex)
        }
        return parts.joined(separator: "\n\n")
    }

    /// What the character's helper is told about its character's home, at
    /// the end of its own prompt: shorter, as it is sent off on an errand.
    /// One that can't write is told to pass on what is worth remembering.
    func helperInstructions(canWrite: Bool = true) -> String {
        let reading = """
            # Your character's home

            The character you work for has a home of its own at \(root.path), where it keeps what it remembers from one conversation to the next. Before you start, read \(index.path), which lists its memories in \(memory.path), a line each, and read the ones that bear on what you were sent to do.
            """
        guard canWrite else {
            return reading + " You can read there without asking, but can't write there: if you learn something worth remembering, say so when you report back."
        }
        return reading + """
             If you learn something that will help in a later conversation, such as how the person likes the work done, remember it there as your character would: a Markdown file in \(memory.path), starting with a few lines of YAML (`name`, `description`, `type`: user, feedback, project or reference, and `updated`), and a line for it in MEMORY.md. Change or delete a memory that has turned out wrong. Anything else worth keeping goes in \(notes.path). You can read and write there without asking.
            """
    }

    /// The index as the character is shown it: as it is, but cut off after
    /// `shownIndexLines` lines, saying so, or a line saying there's nothing
    /// in it yet.
    var shownIndex: String {
        let text = ((try? String(contentsOf: index, encoding: .utf8)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "(Nothing yet.)" }
        let lines = text.components(separatedBy: "\n")
        guard lines.count > Self.shownIndexLines else { return text }
        let left = lines.count - Self.shownIndexLines
        return lines.prefix(Self.shownIndexLines).joined(separator: "\n")
            + "\n\n(MEMORY.md goes on for \(left) more line\(left == 1 ? "" : "s"), which aren't shown here: it is too long. Read the file for the rest, and make it shorter.)"
    }

    /// Whether the character may read and write `path` without being asked,
    /// because it is in its home. A relative path is taken from `directory`,
    /// and never allowed without one. Both are made absolute, with `..` and
    /// links followed, so a way out of the home, such as `home/../lot` or a
    /// link in the home to somewhere else, isn't in it; and neither is the
    /// folder of homes, or another character's.
    func allowsWithoutAsking(path: String, from directory: URL? = nil) -> Bool {
        let absolute: String
        if path.hasPrefix("/") {
            absolute = path
        } else if let directory {
            absolute = directory.path + "/" + path
        } else {
            return false
        }
        guard !absolute.contains("\0"),
              let wanted = Self.resolved(absolute),
              let home = Self.resolved(root.path) else { return false }
        return wanted.count >= home.count && Array(wanted.prefix(home.count)) == home
    }

    /// The parts of the absolute `path` where it really leads, with `.` and
    /// `..` taken away and every link followed, whether what it leads to is
    /// there or not; or `nil` if it isn't absolute, or goes round in links.
    static func resolved(_ path: String) -> [String]? {
        guard path.hasPrefix("/") else { return nil }
        var resolved: [String] = []
        var pending: [String] = Array(path.split(separator: "/").map(String.init).reversed())
        var links = 0
        while let part = pending.popLast() {
            switch part {
            case ".":
                continue
            case "..":
                if !resolved.isEmpty { resolved.removeLast() }
            default:
                let candidate = "/" + (resolved + [part]).joined(separator: "/")
                if let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: candidate) {
                    links += 1
                    guard links <= 40 else { return nil }
                    if destination.hasPrefix("/") { resolved = [] }
                    pending.append(contentsOf: destination.split(separator: "/").map(String.init).reversed())
                } else {
                    resolved.append(part)
                }
            }
        }
        return resolved
    }
}

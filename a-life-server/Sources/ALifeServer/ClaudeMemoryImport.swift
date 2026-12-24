import Foundation

/// Brings the memories Claude Code kept for the characters before they had
/// homes, its auto-memory, into their homes (see `AgentHomes`): once for
/// each home, when it is made, or with the `import-memories` command.
///
/// Claude Code keeps a working directory's memories in
/// `CLAUDE_CONFIG_DIR/projects/<slug>/memory/` (see `ClaudeCode.slug(of:)`),
/// so they belong to a folder, not a character: the characters who work in
/// the same directory, such as the Builder, the Conservationist and the Team
/// Lead on the lot, shared theirs. Nothing says which of them wrote what, so
/// a shared folder is brought into each of their homes, with a heading in
/// the index naming the others.
///
/// This is the one part of the server that reads `CLAUDE_CONFIG_DIR`, and it
/// never changes or deletes anything there. It can be deleted, with its
/// command, once nobody has old memories left.
struct ClaudeMemoryImport: Sendable {
    /// Claude Code's own folder, `CLAUDE_CONFIG_DIR`, which is only read.
    let configDirectory: URL
    /// The lot, where the characters who work on the lot work.
    let lot: URL
    /// The a*life checkout, where the characters who work on a*life work,
    /// if there is one.
    let repository: URL?
    /// Where the projects that are git repositories are cloned.
    let projects: URL

    /// The memory of the characters `claudeCode` plays, as the environment
    /// says where Claude Code keeps it and where the projects are.
    init(claudeCode: ClaudeCode, environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.init(
            configDirectory: Self.configDirectory(in: environment), lot: claudeCode.lot, repository: claudeCode.repository,
            projects: ClaudeCode.projectsDirectory(in: environment)
        )
    }

    /// The memory of the characters, as the environment says, for the
    /// command, which runs without the rest of the server.
    init(environment: [String: String]) {
        self.init(
            configDirectory: Self.configDirectory(in: environment),
            lot: (try? Players.lotDirectory(in: environment)) ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("a-life-lot"),
            repository: try? ClaudeCode.findRepository(in: environment),
            projects: ClaudeCode.projectsDirectory(in: environment)
        )
    }

    init(configDirectory: URL, lot: URL, repository: URL?, projects: URL) {
        self.configDirectory = configDirectory
        self.lot = lot
        self.repository = repository
        self.projects = projects
    }

    /// Where Claude Code keeps its settings, sessions and memories:
    /// `CLAUDE_CONFIG_DIR`, or `~/.claude` unless it is set.
    static func configDirectory(in environment: [String: String]) -> URL {
        if let path = environment["CLAUDE_CONFIG_DIR"], !path.isEmpty {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true)
    }

    // MARK: Whose memories are where

    /// One character's old memories, in the folder Claude Code kept them in.
    struct Memories: Equatable, Sendable {
        /// The slug of the character's working directory, which names the folder.
        let slug: String
        /// The folder, `projects/<slug>/memory/` in `CLAUDE_CONFIG_DIR`.
        let folder: URL
        /// The names of the other characters on the lot who work in the same
        /// directory, and so shared these memories.
        let sharedWith: [String]
        /// How many memories there are, not counting the index.
        let count: Int

        /// What `HOME.md`'s `brought_over` says once they're brought over.
        var source: String { "claude-code:\(slug)" }
    }

    /// The folder Claude Code keeps the memories of the working directory
    /// with the slug `slug` in.
    func folder(for slug: String) -> URL {
        configDirectory
            .appendingPathComponent("projects", isDirectory: true)
            .appendingPathComponent(slug, isDirectory: true)
            .appendingPathComponent("memory", isDirectory: true)
    }

    /// The slugs Claude Code may have given `character`'s working directory,
    /// as `ClaudeCode.launch` starts it there: of its path, and of where the
    /// path leads with its links followed, which is what Claude Code sees.
    /// None if it has no working directory here.
    func slugs(of character: Character) -> [String] {
        guard let directory = ClaudeCode.workingDirectory(for: character.workspace, lot: lot, repository: repository, projects: projects) else {
            return []
        }
        var paths = [directory.path]
        if let resolved = AgentHome.resolved(directory.path) {
            paths.append("/" + resolved.joined(separator: "/"))
        }
        var found: [String] = []
        for slug in paths.map(ClaudeCode.slug(of:)) where !found.contains(slug) {
            found.append(slug)
        }
        return found
    }

    /// `character`'s old memories, and who else on the lot, in `cast`,
    /// shared them; or `nil` if Claude Code kept none for its working
    /// directory.
    func memories(of character: Character, among cast: [Character]) -> Memories? {
        for slug in slugs(of: character) {
            let place = self.folder(for: slug)
            guard let count = Self.memoryCount(in: place) else { continue }
            let sharedWith = cast.filter { $0.id != character.id && self.slugs(of: $0).contains(slug) }.map(\.name)
            return Memories(slug: slug, folder: place, sharedWith: sharedWith, count: count)
        }
        return nil
    }

    /// The memory folders in `CLAUDE_CONFIG_DIR` with something in them that
    /// no character in `cast` works in, such as one of an agent taken away,
    /// or a directory of the person's own. They're left as they are.
    func unclaimedFolders(by cast: [Character]) -> [URL] {
        let claimed = Set(cast.flatMap(slugs(of:)))
        let slugsFolder = configDirectory.appendingPathComponent("projects", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: slugsFolder.path)) ?? []
        return names.sorted()
            .filter { !claimed.contains($0) && Self.memoryCount(in: self.folder(for: $0)) != nil }
            .map { self.folder(for: $0) }
    }

    /// How many memories `folder` has, not counting its index; or `nil` if
    /// it isn't there, or has neither a memory nor anything in its index.
    static func memoryCount(in folder: URL) -> Int? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return nil }
        let count = names.filter { $0 != Self.index && $0.hasSuffix(".md") && Self.isPlainFile(folder.appendingPathComponent($0)) }.count
        let indexText = (try? String(contentsOf: folder.appendingPathComponent(index), encoding: .utf8)) ?? ""
        guard count > 0 || !indexText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return count
    }

    /// The name of the index of the memories, in Claude Code's folders and
    /// in the homes alike.
    static let index = "MEMORY.md"

    /// Whether `file` is a file, rather than a folder or a link.
    private static func isPlainFile(_ file: URL) -> Bool {
        let type = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.type] as? FileAttributeType
        return type == .typeRegular
    }

    // MARK: Bringing them over

    /// Brings `character`'s old memories into `home`, if it has some and the
    /// home has none yet, with `cast` the characters who may have shared
    /// them. Says what was brought over, or `nil` if nothing was.
    @discardableResult
    func bringOverIfAny(for character: Character, among cast: [Character], into home: AgentHome) throws -> Memories? {
        guard home.hasNoMemoriesYet, let memories = memories(of: character, among: cast) else { return nil }
        try bringOver(memories, into: home)
        return memories
    }

    /// Copies `memories` into `home`, which has none yet: each memory with
    /// its front matter made plain (see `plain(_:modified:)`), anything
    /// else in the folder as it is, and the index as it is, below a heading
    /// naming the others if they were shared. A file the home has already
    /// is left as it is. Then says so in `HOME.md`'s `brought_over`.
    /// Nothing in Claude Code's folder is changed.
    func bringOver(_ memories: Memories, into home: AgentHome) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: home.memory, withIntermediateDirectories: true)
        let names = try manager.contentsOfDirectory(atPath: memories.folder.path).sorted()
        for name in names where name != Self.index && !name.hasPrefix(".") {
            let source = memories.folder.appendingPathComponent(name)
            let destination = home.memory.appendingPathComponent(name)
            guard Self.isPlainFile(source), !manager.fileExists(atPath: destination.path) else { continue }
            if name.hasSuffix(".md"), let text = try? String(contentsOf: source, encoding: .utf8) {
                let modified = (try? manager.attributesOfItem(atPath: source.path))?[.modificationDate] as? Date
                try Data(Self.plain(text, modified: modified).utf8).write(to: destination, options: .atomic)
            } else {
                try manager.copyItem(at: source, to: destination)
            }
        }

        let index = (try? String(contentsOf: memories.folder.appendingPathComponent(Self.index), encoding: .utf8)) ?? ""
        let heading = memories.sharedWith.isEmpty ? "" : Self.heading(sharedWith: memories.sharedWith)
        // The home has no memories yet, but whatever is in its index stays.
        let before = (try? String(contentsOf: home.index, encoding: .utf8)) ?? ""
        let kept = before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : before + "\n"
        try Data((kept + heading + index).utf8).write(to: home.index, options: .atomic)

        try home.recordBroughtOver(memories.source)
    }

    /// The heading above the memories in the index of a home they were
    /// brought into from a folder shared with the characters `names`.
    static func heading(sharedWith names: [String]) -> String {
        """
        ## Brought over from the memory you shared with \(list(names.map { "the \($0)" }))

        Delete the ones that aren't yours.


        """
    }

    /// `text`, a memory as Claude Code writes it, with its front matter made
    /// plain: its `name` and `description` as they were, its `type` and when
    /// it was `updated`, from its `metadata` (`type` and `modified`, of
    /// which only the day is kept), or the day the file was `modified` if
    /// it doesn't say, and nothing else of Claude Code's, such as the
    /// session it came from or `node_type`. What comes after the front
    /// matter is as it was. A memory without front matter is left as it is.
    static func plain(_ text: String, modified: Date?) -> String {
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) == "---",
              let end = lines.indices.dropFirst().first(where: { lines[$0].trimmingCharacters(in: .whitespacesAndNewlines) == "---" }) else {
            return text
        }
        let ending = lines[0].hasSuffix("\r") ? "\r" : ""

        // The entries at the top level, each with the lines below it that
        // carry it on, such as those of `metadata`.
        var entries: [(key: String, lines: [String])] = []
        for line in lines[1..<end] {
            if let found = Self.key(of: line) {
                entries.append((found, [line]))
            } else if !entries.isEmpty {
                entries[entries.count - 1].lines.append(line)
            }
        }
        func entryLines(_ wanted: String) -> [String]? { entries.first { $0.key == wanted }?.lines }
        func topLevel(_ wanted: String) -> String? { entryLines(wanted).flatMap { Self.value(of: $0[0]) } }
        /// The value of `wanted` among the lines below `metadata`.
        func inMetadata(_ wanted: String) -> String? {
            guard let below = entryLines("metadata")?.dropFirst() else { return nil }
            let line = below.first { Self.key(of: String($0.drop { $0 == " " || $0 == "\t" })) == wanted }
            return line.flatMap { Self.value(of: $0) }
        }

        var made = ["---" + ending]
        made += entryLines("name") ?? []
        made += entryLines("description") ?? []
        if let type = topLevel("type") ?? inMetadata("type") {
            made.append("type: \(type)" + ending)
        }
        let updated = (topLevel("updated") ?? inMetadata("modified") ?? topLevel("modified")).map { Self.day(of: $0) }
            ?? modified.map { Self.day(of: $0) }
        if let updated {
            made.append("updated: \(updated)" + ending)
        }
        made += lines[end...]
        return made.joined(separator: "\n")
    }

    /// The key of a line of front matter at the top level, if it has one.
    private static func key(of line: String) -> String? {
        guard let first = line.first, first != " ", first != "\t", first != "#", first != "-",
              let colon = line.firstIndex(of: ":") else { return nil }
        return line[..<colon].trimmingCharacters(in: .whitespaces)
    }

    /// What comes after the colon of a line of front matter, if anything.
    private static func value(of line: String) -> String? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// The day `value`, a date and time such as `2026-12-23T20:51:24.529Z`,
    /// was on, such as `2026-12-23`; or `value` as it is if it doesn't start
    /// with one.
    static func day(of value: String) -> String {
        var plain = Substring(value)
        if plain.count >= 2, let first = plain.first, first == plain.last, first == "\"" || first == "'" {
            plain = plain.dropFirst().dropLast()
        }
        let day = plain.prefix(10)
        let isDay = day.count == 10 && day.enumerated().allSatisfy { offset, character in
            offset == 4 || offset == 7 ? character == "-" : character.isASCII && character.isNumber
        }
        return isDay ? String(day) : value
    }

    /// The day `date` was on, where the server is.
    private static func day(of date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// `items` as a list in a sentence: `a`, `a and b`, `a, b and c`.
    static func list(_ items: [String]) -> String {
        guard let last = items.last else { return "" }
        return items.count == 1 ? last : items.dropLast().joined(separator: ", ") + " and " + last
    }

    /// What the log and the command say about bringing `memories` over for
    /// the character named `name`.
    static func describe(_ memories: Memories, of name: String) -> String {
        let count = memories.count == 1 ? "1 memory" : "\(memories.count) memories"
        let shared = memories.sharedWith.isEmpty ? "" : " (shared with \(list(memories.sharedWith.map { "the \($0)" })))"
        return "the \(name)'s \(count) from \(memories.folder.path)\(shared)"
    }
}

/// `ALifeServer import-memories [--confirmed]`: brings the memories Claude
/// Code kept for each character on the lot into its home, as the server
/// does when it first makes a home (see `ClaudeMemoryImport`), for a home
/// made before the server did that, or to look first.
///
/// Without `--confirmed` it only says, for each character, which folder it
/// would bring over and whether it was shared, and changes nothing. With
/// `--confirmed` it brings them over into the homes that have none yet,
/// making those that aren't there. Nothing in `CLAUDE_CONFIG_DIR` is
/// changed or deleted, and nothing else of the server starts.
enum ImportMemories {
    /// The command's name, as it is given to the server.
    static let command = "import-memories"

    /// What has to be given for the memories to be brought over, rather
    /// than only said.
    static let confirmed = "--confirmed"

    /// Brings over, if `confirmed`, or else says what it would bring over,
    /// for the cast and the folders the environment says; and says how it
    /// went.
    static func run(confirmed: Bool, environment: [String: String]) -> (succeeded: Bool, said: String) {
        let cast: [Character]
        do {
            cast = try Cast.layers(in: environment).all
        } catch {
            return (false, "\(error)\nNothing was changed.")
        }
        let importer = ClaudeMemoryImport(environment: environment)
        let homes = AgentHomes(directory: AgentHomes.directory(in: environment))
        var said: [String] = []
        var succeeded = true

        for character in cast {
            let who = "The \(character.name) (\(character.id))"
            guard let memories = importer.memories(of: character, among: cast) else {
                let looked = importer.slugs(of: character).first.map { " in \(importer.folder(for: $0).path)" } ?? ""
                said.append("\(who) has no memories from Claude Code\(looked) to bring over.")
                continue
            }
            let home = AgentHome(id: character.id, root: homes.folder(for: character.id))
            guard home.hasNoMemoriesYet else {
                said.append("\(who) has memories in its home already, in \(home.memory.path), so nothing is brought over from \(memories.folder.path).")
                continue
            }
            guard confirmed else {
                said.append("\(who): would bring \(ClaudeMemoryImport.describe(memories, of: character.name)) over into \(home.root.path).")
                continue
            }
            do {
                let made = try homes.home(for: character)
                try importer.bringOver(memories, into: made)
                said.append("\(who): brought \(ClaudeMemoryImport.describe(memories, of: character.name)) over into \(made.root.path).")
            } catch {
                succeeded = false
                said.append("Couldn't bring the \(character.name)'s memories over into \(home.root.path): \(error)")
            }
        }

        let unclaimed = importer.unclaimedFolders(by: cast)
        if !unclaimed.isEmpty {
            said.append("No character on the lot works where these were kept, so they are left as they are: \(unclaimed.map(\.path).joined(separator: ", ")).")
        }
        if confirmed {
            said.append("Nothing in \(importer.configDirectory.path) was changed or deleted.")
        } else {
            said.append("Nothing was changed. Run this again with \(Self.confirmed) to bring them over, into the homes that have no memories yet.")
        }
        return (succeeded, said.joined(separator: "\n"))
    }

    /// Runs the command with what came after its name on the command line,
    /// and returns the status to exit with.
    static func main(_ arguments: [String]) -> Int32 {
        guard arguments.allSatisfy({ $0 == confirmed }) else {
            FileHandle.standardError.write(Data("To see what would be brought over: \(command). To bring it over: \(command) \(confirmed)\n".utf8))
            return 1
        }
        let (succeeded, said) = run(confirmed: arguments.contains(confirmed), environment: ProcessInfo.processInfo.environment)
        (succeeded ? FileHandle.standardOutput : FileHandle.standardError).write(Data((said + "\n").utf8))
        return succeeded ? 0 : 1
    }
}

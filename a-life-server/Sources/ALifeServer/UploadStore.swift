import ALifeAPI
import Foundation
import Vapor

/// The files handed over in the characters' conversations, both ways: the
/// pictures, videos and files you upload for a character, and the ones a
/// character saves for you. They're kept for as long as the conversation
/// lasts.
///
/// Each conversation has a folder of its own, in a folder per character:
///
/// ```
/// uploads/<character>/<conversation>/<upload id>/<file name>   what was handed over
/// uploads/<character>/<conversation>/for-you/                  what the character saves for you
/// ```
///
/// The conversation's folder is the one the character's Claude Code is
/// given with `--add-dir`, so it reads what you hand it, and saves what it
/// hands you, as it would in its own workspace. A conversation's folder
/// goes when the character starts over or leaves the lot, and when the
/// server starts, every one goes but those of the characters still waiting
/// for the usage limit to reset (`sweep(keeping:)`).
///
/// The conversations here aren't always the session's own: a character
/// carried on after a restart (see `PendingContinues`) is in a new
/// conversation as far as the front ends know, but goes on with the files
/// of the one it was in, so this keeps which is whose.
actor UploadStore {
    /// The folder in a conversation's folder that the character saves what
    /// it hands you in.
    static let handBackFolderName = "for-you"

    /// A file handed over, and where it is kept.
    struct Stored: Sendable {
        let upload: Upload
        let file: URL
        let character: String
        let conversation: String
    }

    /// A file you are uploading, while it comes in.
    struct Reservation: Sendable {
        let id: String
        let filename: String
        let contentType: String
        let speaker: String
        let character: String
        let conversation: String
        /// Where it is written.
        let file: URL
    }

    /// The folder every character's folder is in.
    let directory: URL
    /// The conversation whose files each character has now, by character.
    private var current: [String: String] = [:]
    /// Every file handed over in a current conversation, by its id.
    private var stored: [String: Stored] = [:]
    /// The files each character saved for you that were too big to hand
    /// over, so each is said only once, by character.
    private var refused: [String: Set<String>] = [:]
    private let logger: Logger

    init(directory: URL, logger: Logger = Logger(label: "a-life.uploads")) {
        self.directory = directory
        self.logger = logger
    }

    /// Where the files are kept: `ALIFE_UPLOADS_DIR`, or `uploads` in the
    /// state directory unless it is set.
    static func directory(in environment: [String: String] = ProcessInfo.processInfo.environment, state: URL) -> URL {
        environment["ALIFE_UPLOADS_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
            ?? state.appendingPathComponent("uploads", isDirectory: true)
    }

    // MARK: Conversations

    /// The conversation whose files the character `character` has now.
    func conversation(of character: String) -> String? {
        current[character]
    }

    /// The character `character` is in `conversation` from now on, whose
    /// files it keeps. The files of the conversation it was in go.
    func begin(_ conversation: String, for character: String) {
        guard Self.isSafe(conversation), Self.isSafe(character) else {
            logger.error("Won't keep files for \(character)'s conversation \(conversation): that isn't a name for a folder")
            return
        }
        let previous = current.updateValue(conversation, forKey: character)
        refused[character] = nil
        if let previous, previous != conversation {
            drop(character, previous)
        }
    }

    /// The folder of the character's conversation now, with the folder for
    /// what it hands you in it, made if they aren't there. `nil` if it
    /// isn't in a conversation, or the folders can't be made.
    func folder(of character: String) -> URL? {
        guard let conversation = current[character] else { return nil }
        let folder = conversationFolder(character, conversation)
        do {
            try FileManager.default.createDirectory(
                at: folder.appendingPathComponent(Self.handBackFolderName, isDirectory: true),
                withIntermediateDirectories: true
            )
        } catch {
            logger.error("Couldn't make \(folder.path) for the files handed over to and by \(character): \(error)")
            return nil
        }
        return folder
    }

    /// The character has left the lot: its files go, every conversation's.
    func remove(character: String) {
        guard Self.isSafe(character) else { return }
        current[character] = nil
        refused[character] = nil
        stored = stored.filter { $0.value.character != character }
        let folder = directory.appendingPathComponent(character, isDirectory: true)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        do {
            try FileManager.default.removeItem(at: folder)
            logger.info("Threw away the files handed over to and by \(character), who left the lot")
        } catch {
            logger.error("Couldn't throw away \(folder.path): \(error)")
        }
    }

    // MARK: What you hand over

    /// Makes room for a file you are uploading to the character's
    /// conversation now. Once it is written, `keep` it, or `discard` it if
    /// it couldn't be. Throws if the character isn't in a conversation.
    func reserve(filename: String, contentType: String, for character: String, speaker: String = "You") throws -> Reservation {
        guard let conversation = current[character] else {
            throw Abort(.conflict, reason: "There's no conversation to hand anything over in.")
        }
        let id = UUID().uuidString
        let name = Self.sanitised(filename)
        let folder = conversationFolder(character, conversation).appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return Reservation(
            id: id, filename: name, contentType: contentType, speaker: speaker,
            character: character, conversation: conversation, file: folder.appendingPathComponent(name)
        )
    }

    /// The file `reservation` made room for is written, and is `size`
    /// bytes: it is kept, for as long as its conversation is. Throws if the
    /// conversation ended meanwhile.
    func keep(_ reservation: Reservation, size: Int) throws -> Upload {
        guard current[reservation.character] == reservation.conversation else {
            discard(reservation)
            throw Abort(.conflict, reason: "The conversation was started over while the file came in.")
        }
        let upload = Upload(
            id: reservation.id, filename: reservation.filename, contentType: reservation.contentType, size: size,
            speaker: reservation.speaker, path: reservation.file.path, sharedAt: Date()
        )
        stored[upload.id] = Stored(upload: upload, file: reservation.file, character: reservation.character, conversation: reservation.conversation)
        return upload
    }

    /// Throws away a file that couldn't be written in full.
    func discard(_ reservation: Reservation) {
        try? FileManager.default.removeItem(at: reservation.file.deletingLastPathComponent())
    }

    /// The file with the id `id`, if it was handed over in the conversation
    /// the character `character` is in now.
    func find(_ id: String, of character: String) -> Stored? {
        guard let found = stored[id], found.character == character, current[character] == found.conversation,
              FileManager.default.fileExists(atPath: found.file.path)
        else { return nil }
        return found
    }

    // MARK: What the character hands over

    /// Hands over what the character `character` has saved for you since
    /// it was last asked: each file in its conversation's `for-you` folder
    /// is moved in with the others, as `speaker`'s, and returned, in the
    /// order of their names. Folders, links and hidden files stay where
    /// they are. A file over `Upload.maxSize` stays too, and is returned in
    /// `refused` once, as why, to tell the character.
    func collectHandedBack(by character: String, speaker: String) -> (handed: [Upload], refused: [String]) {
        guard let conversation = current[character] else { return ([], []) }
        let fileManager = FileManager.default
        let folder = conversationFolder(character, conversation)
        let outbox = folder.appendingPathComponent(Self.handBackFolderName, isDirectory: true)
        guard let names = try? fileManager.contentsOfDirectory(atPath: outbox.path) else { return ([], []) }
        var handed: [Upload] = []
        var refusedNow: [String] = []
        for name in names.sorted() where !name.hasPrefix(".") {
            let file = outbox.appendingPathComponent(name)
            // Not following links: only a file itself is handed over.
            guard let attributes = try? fileManager.attributesOfItem(atPath: file.path),
                  attributes[.type] as? FileAttributeType == .typeRegular
            else { continue }
            let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
            if Upload.isTooBig(size) {
                let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                if refused[character, default: []].insert("\(name)|\(size)|\(modified)").inserted {
                    logger.warning("\(speaker) saved \(name) for you, but it is \(Upload.describe(size: size)), over the \(Upload.describe(size: Upload.maxSize)) a file can be, so it wasn't handed over")
                    refusedNow.append("\(Upload.tooBig(name, size: size)) So it wasn't handed over, and is still in \(outbox.path).")
                }
                continue
            }
            let id = UUID().uuidString
            let filename = Self.sanitised(name)
            let destination = folder.appendingPathComponent(id, isDirectory: true).appendingPathComponent(filename)
            do {
                try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fileManager.moveItem(at: file, to: destination)
            } catch {
                try? fileManager.removeItem(at: destination.deletingLastPathComponent())
                logger.error("Couldn't hand \(file.path) over from \(speaker): \(error)")
                continue
            }
            let upload = Upload(
                id: id, filename: filename, contentType: Self.contentType(of: filename), size: size,
                speaker: speaker, path: destination.path, sharedAt: Date()
            )
            stored[id] = Stored(upload: upload, file: destination, character: character, conversation: conversation)
            handed.append(upload)
            logger.info("\(speaker) handed over \(filename) (\(Upload.describe(size: size)))")
        }
        return (handed, refusedNow)
    }

    // MARK: Cleaning up

    /// Throws away the files of every conversation but those in `keeping`,
    /// by character: those of the characters waiting for the usage limit,
    /// who carry on in them. Run when the server starts, before anyone can
    /// hand anything over. Anything in the folder this didn't make is left
    /// alone, and said. Returns how many conversations' files went, and how
    /// many bytes that freed.
    @discardableResult
    func sweep(keeping: [String: String]) -> (conversations: Int, bytes: Int) {
        let fileManager = FileManager.default
        guard let characters = try? fileManager.contentsOfDirectory(atPath: directory.path) else { return (0, 0) }
        var conversations = 0
        var bytes = 0
        for character in characters.sorted() {
            let characterFolder = directory.appendingPathComponent(character, isDirectory: true)
            guard Self.isSafe(character), Self.isDirectory(characterFolder) else {
                logger.notice("Left \(characterFolder.path) alone in the uploads folder: a*life didn't put it there")
                continue
            }
            for conversation in ((try? fileManager.contentsOfDirectory(atPath: characterFolder.path)) ?? []).sorted() {
                let folder = characterFolder.appendingPathComponent(conversation, isDirectory: true)
                guard Self.isSafe(conversation), Self.isDirectory(folder) else {
                    logger.notice("Left \(folder.path) alone in the uploads folder: a*life didn't put it there")
                    continue
                }
                if keeping[character] == conversation {
                    logger.notice("Kept the files of \(character)'s conversation, which carries on after the usage limit")
                    continue
                }
                let size = Self.size(of: folder)
                do {
                    try fileManager.removeItem(at: folder)
                    conversations += 1
                    bytes += size
                } catch {
                    logger.error("Couldn't throw away \(folder.path): \(error)")
                }
            }
            if ((try? fileManager.contentsOfDirectory(atPath: characterFolder.path)) ?? ["?"]).isEmpty {
                try? fileManager.removeItem(at: characterFolder)
            }
        }
        if conversations > 0 {
            logger.notice("Threw away the files of \(conversations) conversation(s) that ended, freeing \(Upload.describe(size: bytes))")
        }
        return (conversations, bytes)
    }

    // MARK: Plumbing

    private func conversationFolder(_ character: String, _ conversation: String) -> URL {
        directory.appendingPathComponent(character, isDirectory: true).appendingPathComponent(conversation, isDirectory: true)
    }

    /// Throws away a conversation's files.
    private func drop(_ character: String, _ conversation: String) {
        stored = stored.filter { !($0.value.character == character && $0.value.conversation == conversation) }
        let folder = conversationFolder(character, conversation)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        do {
            try FileManager.default.removeItem(at: folder)
            logger.info("Threw away the files handed over in \(character)'s conversation that ended")
        } catch {
            logger.error("Couldn't throw away \(folder.path): \(error)")
        }
    }

    /// Whether `name` is an id this makes a folder of: letters, digits,
    /// dashes and underscores, as character ids, conversation ids and
    /// upload ids are.
    static func isSafe(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 128 && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    /// A file's name, made safe to keep: only its last part, without
    /// anything that would make it hidden or go elsewhere, and not too long.
    static func sanitised(_ filename: String) -> String {
        let last = filename.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        var name = String(last.filter { $0 != "\0" && !$0.isNewline })
        while name.hasPrefix(".") { name.removeFirst() }
        name = name.trimmingCharacters(in: .whitespaces)
        if name.count > 200 {
            let ext = (name as NSString).pathExtension
            name = String(name.prefix(200 - ext.count - 1)) + (ext.isEmpty ? "" : "." + ext)
        }
        return name.isEmpty ? "upload" : name
    }

    /// What kind of file `filename` is, by its extension, as a MIME type.
    static func contentType(of filename: String) -> String {
        let ext = (filename as NSString).pathExtension.lowercased()
        if let type = HTTPMediaType.fileExtension(ext) {
            return "\(type.type)/\(type.subType)"
        }
        if ["md", "markdown"].contains(ext) { return "text/markdown" }
        if ["swift", "yaml", "yml", "log", "toml", "sh", "py", "rb", "ts", "tsx", "kt", "rs", "go", "diff", "patch"].contains(ext) {
            return "text/plain"
        }
        return "application/octet-stream"
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// How many bytes the files in `folder` take, all the way down.
    private static func size(of folder: URL) -> Int {
        guard let files = FileManager.default.enumerator(atPath: folder.path) else { return 0 }
        var total = 0
        while let path = files.nextObject() as? String {
            let attributes = try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(path).path)
            if attributes?[.type] as? FileAttributeType == .typeRegular {
                total += (attributes?[.size] as? NSNumber)?.intValue ?? 0
            }
        }
        return total
    }
}

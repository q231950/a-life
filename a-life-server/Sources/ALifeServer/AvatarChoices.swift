import Foundation
import Vapor

/// The avatars chosen for the characters in a front end's avatar picker,
/// kept in a small JSON file so a restart of the server doesn't forget
/// them, as `ModelChoices` keeps the models.
///
/// The file, `avatars.json` in the server's state directory, has an entry
/// for each character whose avatar was changed from the agents file's,
/// with the agents file's avatar at the time:
///
/// ```json
/// {
///   "builder" : {
///     "avatar" : "fang",
///     "file_avatar" : "bolt"
///   }
/// }
/// ```
///
/// A choice lasts until the agents file gives the character another avatar,
/// which is the newer word, until the picker goes back to the file's, or
/// until the server no longer has the avatar chosen. Without a file,
/// choices are kept in memory only.
actor AvatarChoices {
    /// The avatar chosen for one character.
    struct Entry: Codable, Equatable, Sendable {
        var avatar: String
        /// The agents file's avatar when it was chosen. If the file now says
        /// another, the choice is dropped.
        var fileAvatar: String?

        enum CodingKeys: String, CodingKey {
            case avatar
            case fileAvatar = "file_avatar"
        }
    }

    /// The file they're kept in, or `nil` to keep them in memory only.
    let file: URL?
    private var entries: [String: Entry] = [:]
    private let logger: Logger

    /// Reads what `file` holds, if it is there.
    init(file: URL?, logger: Logger = Logger(label: "a-life.avatars")) {
        self.file = file
        self.logger = logger
        guard let file, FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            entries = try JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: file))
        } catch {
            logger.error("Couldn't read the avatars chosen in the app from \(file.path), so every character wears the agents file's: \(error)")
        }
    }

    /// Every choice, by character id.
    var all: [String: Entry] { entries }

    /// The avatar the character `id` wears when the server starts: the one
    /// chosen for it before, unless the agents file has given it another
    /// since (`fileAvatar`, already checked to be one of the server's), or
    /// the server no longer has it; or else the agents file's.
    func avatar(for id: String, fileAvatar: String?) -> String? {
        guard let entry = entries[id] else { return fileAvatar }
        guard entry.fileAvatar == fileAvatar, AvatarCatalogue.avatar(entry.avatar) != nil else {
            logger.notice("The \(entry.avatar) avatar chosen in the app for \(id) is dropped: the agents file gives it \(fileAvatar ?? "none") now, or the server has no such avatar")
            entries[id] = nil
            save()
            return fileAvatar
        }
        return entry.avatar
    }

    /// Remembers that `avatar` was chosen for the character `id`, whose
    /// agents file gives it `fileAvatar`; `nil`, or the agents file's own,
    /// forgets the choice.
    func choose(_ avatar: String?, for id: String, fileAvatar: String?) {
        let entry = avatar.flatMap { $0 == fileAvatar ? nil : Entry(avatar: $0, fileAvatar: fileAvatar) }
        guard entries[id] != entry else { return }
        entries[id] = entry
        save()
    }

    private func save() {
        guard let file else { return }
        do {
            if entries.isEmpty {
                if FileManager.default.fileExists(atPath: file.path) {
                    try FileManager.default.removeItem(at: file)
                }
                return
            }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(entries).write(to: file, options: .atomic)
        } catch {
            logger.error("Couldn't write the avatars chosen in the app to \(file.path): \(error)")
        }
    }
}

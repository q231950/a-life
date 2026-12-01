import Foundation

/// A picture, a video or a file you picked to hand to a character with your
/// next message, not yet uploaded. `AgentSession.send(_:attachments:)`
/// uploads it as it sends the message.
public struct PendingAttachment: Identifiable, Equatable, Sendable {
    public let id: UUID
    /// The file's name, such as `screenshot.png`.
    public var filename: String
    /// What kind of file it is, as a MIME type such as `image/png`.
    public var contentType: String
    /// What is in it.
    public var data: Data

    public init(id: UUID = UUID(), filename: String, contentType: String, data: Data) {
        self.id = id
        self.filename = filename
        self.contentType = contentType
        self.data = data
    }

    /// Whether it is too big to hand over.
    public var isTooBig: Bool { Upload.isTooBig(data.count) }

    /// Whether it is a picture.
    public var isImage: Bool { contentType.lowercased().hasPrefix("image/") }
}

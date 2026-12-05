import Foundation

/// Whether a session's character is working.
public enum RunStatus: String, Codable, Sendable {
    case idle, running, terminated
    /// A value this version doesn't know.
    case unknown

    public init(from decoder: Decoder) throws {
        self = RunStatus(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

/// Why a session last stopped working.
public enum StopReason: String, Codable, Sendable {
    /// The character finished what it was asked to do.
    case endTurn = "end_turn"
    /// A tool call is waiting for a yes or no.
    case requiresAction = "requires_action"
    /// Someone stopped the character.
    case interrupted
    /// The character ran into Claude's 5-hour usage limit, and carries on by
    /// itself once it resets, at the status's `resumesAt`.
    case usageLimit = "usage_limit"
    case unknown

    public init(from decoder: Decoder) throws {
        self = StopReason(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

/// How a message from you got to the character, when it wasn't typed into
/// the app's own message field. It only changes how the message is shown
/// ("You, through Siri"); the speaker is still you.
public enum MessageOrigin: String, Codable, Sendable {
    /// Through Siri, Shortcuts, Spotlight or the Action button, so what was
    /// said may have been misheard.
    case siri
    /// Through the share sheet.
    case share
    /// A value this version doesn't know.
    case unknown

    public init(from decoder: Decoder) throws {
        self = MessageOrigin(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

/// One line of the conversation in a session.
public struct Message: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// Something someone said to the character.
        case user
        /// The character's reply.
        case agent
        case error
    }

    /// The speaker of what a*life says to a character on your behalf, such
    /// as "please continue" once a usage limit has reset. It is a `.user`
    /// message, from a*life rather than from you.
    public static let aLife = "a*life"

    /// The speaker of what you say yourself.
    public static let you = "You"

    public let id: String
    public let kind: Kind
    public let speaker: String
    public let text: String
    /// How it got to the character, if not through the app's own message
    /// field. Left out when it did, and by servers from before it was said.
    public let via: MessageOrigin?

    public init(id: String = UUID().uuidString, kind: Kind, speaker: String, text: String, via: MessageOrigin? = nil) {
        self.id = id
        self.kind = kind
        self.speaker = speaker
        self.text = text
        self.via = via
    }

    /// Who to say said it: the speaker, but for something you said through
    /// Siri or the share sheet, "You, through Siri" or "You, through the
    /// share sheet", so that if Siri misheard you, the odd words make sense
    /// when you read them back. An origin this version doesn't know is just
    /// "You".
    public var shownSpeaker: String {
        guard speaker == Self.you else { return speaker }
        switch via {
        case .siri: return "You, through Siri"
        case .share: return "You, through the share sheet"
        case .unknown, nil: return speaker
        }
    }
}

/// A tool call that is waiting for a yes or no.
public struct Approval: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let toolName: String
    /// The call's input, as text to show.
    public let input: String
    /// The id of the tool call it asks about. If that call is in the
    /// conversation as a `ToolUse`, the approval takes its place, so the two
    /// are shown as one. `nil` from servers from before tool uses were shown.
    public let toolUseID: String?

    public init(id: String = UUID().uuidString, toolName: String, input: String, toolUseID: String? = nil) {
        self.id = id
        self.toolName = toolName
        self.input = input
        self.toolUseID = toolUseID
    }

    enum CodingKeys: String, CodingKey {
        case id, input
        case toolName = "tool_name"
        case toolUseID = "tool_use_id"
    }
}

/// How a tool call that waited for a yes or no was settled.
public enum ApprovalOutcome: String, Codable, Sendable {
    /// You said yes.
    case allowed
    /// You said no.
    case denied
    /// Said yes for you, because auto approve was on in the session.
    case autoApproved = "auto_approved"
    /// Nobody answered: the character was stopped or started over, or no
    /// longer needed it.
    case withdrawn
    /// Settled, but the server didn't say how (servers from before it did),
    /// or said something this version doesn't know.
    case unknown

    public init(from decoder: Decoder) throws {
        self = ApprovalOutcome(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

/// A tool the character used, such as reading a file or running a command,
/// so you can follow along with what it does between its messages.
public struct ToolUse: Codable, Identifiable, Equatable, Sendable {
    /// The tool call's id, which an `Approval` for it carries as its
    /// `toolUseID`.
    public let id: String
    public let toolName: String
    /// What the call does, as short text to show, such as a command or a
    /// file's path.
    public let input: String

    public init(id: String = UUID().uuidString, toolName: String, input: String) {
        self.id = id
        self.toolName = toolName
        self.input = input
    }

    enum CodingKeys: String, CodingKey {
        case id, input
        case toolName = "tool_name"
    }
}

/// A picture, a video or any other file handed over in a conversation: by
/// you to the character, or by the character to you. The server keeps it
/// for as long as the conversation lasts.
public struct Upload: Codable, Identifiable, Equatable, Sendable {
    /// The most a file can be, by either side: 15 MB. The server refuses
    /// anything bigger, and the front ends don't send it.
    public static let maxSize = 15 * 1024 * 1024
    /// The most a picture can be to be shown to the character as a picture,
    /// rather than only as a file it can open: what Claude takes, once it is
    /// written out in base64.
    public static let maxInlineImageSize = 5 * 1024 * 1024 * 3 / 4
    /// The kinds of picture Claude can look at straight away.
    public static let inlineImageTypes: Set<String> = ["image/png", "image/jpeg", "image/gif", "image/webp"]

    public let id: String
    /// The file's name, such as `screenshot.png`.
    public let filename: String
    /// What kind of file it is, as a MIME type such as `image/png`.
    public let contentType: String
    /// How big it is, in bytes.
    public let size: Int
    /// Who handed it over: "You", or the character's name.
    public let speaker: String
    /// Where the file is on the server, which is where the character finds
    /// it.
    public let path: String
    /// When it was handed over, by the server's clock. `nil` if it didn't say.
    public let sharedAt: Date?

    public init(id: String = UUID().uuidString, filename: String, contentType: String, size: Int, speaker: String, path: String, sharedAt: Date? = nil) {
        self.id = id
        self.filename = filename
        self.contentType = contentType
        self.size = size
        self.speaker = speaker
        self.path = path
        self.sharedAt = sharedAt
    }

    /// Whether the character sees it as a picture straight away, not only as
    /// a file it can open.
    public var isInlineImage: Bool {
        Self.inlineImageTypes.contains(contentType.lowercased()) && size <= Self.maxInlineImageSize
    }

    /// Whether a file of `size` bytes is too big to hand over.
    public static func isTooBig(_ size: Int) -> Bool {
        size > maxSize
    }

    /// Why a file called `filename`, of `size` bytes, can't be handed over.
    public static func tooBig(_ filename: String, size: Int) -> String {
        let limit = describe(size: maxSize)
        let shown = describe(size: size)
        // Only just over, it would round to the limit itself.
        return "“\(filename)” is \(shown == limit ? "over \(limit)" : shown); files can be \(limit) at most."
    }

    /// A size in bytes as people say it, such as "240 KB" or "3.4 MB".
    public static func describe(size: Int) -> String {
        guard size >= 1024 else { return size == 1 ? "1 byte" : "\(size) bytes" }
        var value = Double(size)
        var unit = ""
        for next in ["KB", "MB", "GB"] {
            value /= 1024
            unit = next
            if value < 1024 { break }
        }
        let tenths = (value * 10).rounded() / 10
        let shown = tenths < 10 && tenths != tenths.rounded() ? "\(tenths)" : "\(Int(value.rounded()))"
        return "\(shown) \(unit)"
    }

    enum CodingKeys: String, CodingKey {
        case id, filename, size, speaker, path
        case contentType = "content_type"
        case sharedAt = "shared_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        filename = try container.decode(String.self, forKey: .filename)
        contentType = try container.decode(String.self, forKey: .contentType)
        size = try container.decode(Int.self, forKey: .size)
        speaker = try container.decode(String.self, forKey: .speaker)
        path = try container.decode(String.self, forKey: .path)
        // In seconds since 1970, whatever the decoder's own date strategy.
        sharedAt = try container.decodeIfPresent(Double.self, forKey: .sharedAt).map(Date.init(timeIntervalSince1970:))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(filename, forKey: .filename)
        try container.encode(contentType, forKey: .contentType)
        try container.encode(size, forKey: .size)
        try container.encode(speaker, forKey: .speaker)
        try container.encode(path, forKey: .path)
        try container.encodeIfPresent(sharedAt?.timeIntervalSince1970, forKey: .sharedAt)
    }
}

/// One thing in a session's conversation, in the order it happened: a
/// message, a tool the character used, a tool call that asked for a yes
/// or no, with how it was settled once it was, or a file handed over.
public enum ConversationEntry: Equatable, Identifiable, Sendable {
    case message(Message)
    case toolUse(ToolUse)
    /// `outcome` is `nil` while the approval is waiting for an answer.
    case approval(Approval, outcome: ApprovalOutcome?)
    /// A file handed over, by you or by the character.
    case upload(Upload)

    public var id: String {
        switch self {
        case .message(let message): return "message-" + message.id
        case .toolUse(let toolUse): return "tool-" + toolUse.id
        case .approval(let approval, _): return "approval-" + approval.id
        case .upload(let upload): return "upload-" + upload.id
        }
    }
}

extension ConversationEntry: Codable {
    enum CodingKeys: String, CodingKey {
        case type, message, approval, outcome, upload
        case toolUse = "tool_use"
    }

    /// Thrown for an entry this version doesn't know, which is skipped.
    struct UnknownEntry: Error {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .type) {
        case "message":
            self = .message(try container.decode(Message.self, forKey: .message))
        case "tool_use":
            self = .toolUse(try container.decode(ToolUse.self, forKey: .toolUse))
        case "approval":
            self = .approval(
                try container.decode(Approval.self, forKey: .approval),
                outcome: try container.decodeIfPresent(ApprovalOutcome.self, forKey: .outcome)
            )
        case "upload":
            self = .upload(try container.decode(Upload.self, forKey: .upload))
        default:
            throw UnknownEntry()
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .message(let message):
            try container.encode("message", forKey: .type)
            try container.encode(message, forKey: .message)
        case .toolUse(let toolUse):
            try container.encode("tool_use", forKey: .type)
            try container.encode(toolUse, forKey: .toolUse)
        case .approval(let approval, let outcome):
            try container.encode("approval", forKey: .type)
            try container.encode(approval, forKey: .approval)
            try container.encodeIfPresent(outcome, forKey: .outcome)
        case .upload(let upload):
            try container.encode("upload", forKey: .type)
            try container.encode(upload, forKey: .upload)
        }
    }
}

/// A helper a character sent off to do part of its work, like a subagent of
/// a Claude Code session. It works on its own until it reports back to the
/// character that sent it.
public struct Subagent: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    /// What it was sent to do.
    public let task: String

    public init(id: String = UUID().uuidString, task: String) {
        self.id = id
        self.task = task
    }
}

/// How full a character's Claude Code session is, and the model playing it:
/// the tokens its context holds, and when Claude Code compacts it by
/// itself. Each field is `nil` until the session has said it.
public struct SessionContext: Codable, Equatable, Sendable {
    /// The model playing the character, such as `claude-opus-4-7`.
    public var model: String?
    /// How many tokens the character's context holds, as of its last call
    /// to the model. Its helpers' contexts aren't counted.
    public var usedTokens: Int?
    /// How many tokens the context can hold before Claude Code compacts it
    /// by itself. `nil` when it doesn't, or hasn't said.
    public var compactsAt: Int?
    /// How many tokens the context can hold at all, for when it isn't
    /// compacted by itself.
    public var contextWindow: Int?
    /// Whether Claude Code compacts the context by itself as it gets full.
    /// `nil` if it hasn't said.
    public var autoCompact: Bool?
    /// How many tokens the session has gone through in all, since it
    /// started or the server picked it up again: what went into each call
    /// to the model, cache included, and what came out, the character's
    /// calls and its helpers' alike. `nil` until its first call.
    public var spentTokens: Int?

    public init(
        model: String? = nil,
        usedTokens: Int? = nil,
        compactsAt: Int? = nil,
        contextWindow: Int? = nil,
        autoCompact: Bool? = nil,
        spentTokens: Int? = nil
    ) {
        self.model = model
        self.usedTokens = usedTokens
        self.compactsAt = compactsAt
        self.contextWindow = contextWindow
        self.autoCompact = autoCompact
        self.spentTokens = spentTokens
    }

    enum CodingKeys: String, CodingKey {
        case model
        case usedTokens = "used_tokens"
        case compactsAt = "compacts_at"
        case contextWindow = "context_window"
        case autoCompact = "auto_compact"
        case spentTokens = "spent_tokens"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // A field this front end can't read is as good as none.
        model = (try? container.decodeIfPresent(String.self, forKey: .model)) ?? nil
        usedTokens = (try? container.decodeIfPresent(Int.self, forKey: .usedTokens)) ?? nil
        compactsAt = (try? container.decodeIfPresent(Int.self, forKey: .compactsAt)) ?? nil
        contextWindow = (try? container.decodeIfPresent(Int.self, forKey: .contextWindow)) ?? nil
        autoCompact = (try? container.decodeIfPresent(Bool.self, forKey: .autoCompact)) ?? nil
        spentTokens = (try? container.decodeIfPresent(Int.self, forKey: .spentTokens)) ?? nil
    }
}

/// The models a character can run on, by the simple names Claude Code
/// gives them, each the latest of its family: `opus` is whatever Opus is
/// newest. The agents file and the model picker take only these. Listed
/// strongest first.
public enum ClaudeModel: String, Codable, CaseIterable, Sendable {
    case fable, opus, sonnet, haiku

    /// The name to show while the version isn't known, such as "Opus".
    public var name: String {
        rawValue.prefix(1).uppercased() + rawValue.dropFirst()
    }

    /// The names, to say which there are: "fable, opus, sonnet or haiku".
    public static var names: String {
        let names = allCases.map(\.rawValue)
        return names.dropLast().joined(separator: ", ") + " or " + (names.last ?? "")
    }
}

/// One of the models a character can be switched to, as the server's
/// Claude Code describes it: `GET /v1/models`.
public struct ModelOption: Codable, Equatable, Identifiable, Sendable {
    public let model: ClaudeModel
    /// Its name with the version it stands for right now, such as "Opus
    /// 5.5". `nil` if Claude Code hasn't said.
    public let name: String?
    /// What it is good for, in Claude Code's words, such as "For complex
    /// work and everyday tasks".
    public let description: String?
    /// The model it stands for right now, such as `claude-opus-5-5`.
    public let resolved: String?

    public var id: String { model.rawValue }

    /// Its name with its version if known, or else its plain name.
    public var displayName: String { name ?? model.name }

    public init(model: ClaudeModel, name: String? = nil, description: String? = nil, resolved: String? = nil) {
        self.model = model
        self.name = name
        self.description = description
        self.resolved = resolved
    }
}

// MARK: Request bodies

/// `POST /v1/sessions/{id}/messages`
public struct SendMessageRequest: Codable, Equatable, Sendable {
    public var text: String
    /// The ids of the files uploaded to go with it (`POST
    /// /v1/sessions/{id}/uploads`), in order. Left out when there are none,
    /// so servers from before uploads read it as ever.
    public var attachments: [String]
    /// An id the sender chose for the message, a UUID. The server gives the
    /// message this id, and if a message with it is already in the
    /// conversation, adds nothing, so a send that is tried again never says
    /// it twice. Left out when `nil`, and the server chooses.
    public var id: String?
    /// How the message got here, if not through the app's own message field.
    /// Left out when `nil`; older servers ignore it.
    public var via: MessageOrigin?

    public init(text: String, attachments: [String] = [], id: String? = nil, via: MessageOrigin? = nil) {
        self.text = text
        self.attachments = attachments
        self.id = id
        self.via = via
    }

    enum CodingKeys: String, CodingKey {
        case text, attachments, id, via
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Only attachments, and no text, is fine too.
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        attachments = try container.decodeIfPresent([String].self, forKey: .attachments) ?? []
        id = try container.decodeIfPresent(String.self, forKey: .id)
        via = try container.decodeIfPresent(MessageOrigin.self, forKey: .via)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(text, forKey: .text)
        if !attachments.isEmpty {
            try container.encode(attachments, forKey: .attachments)
        }
        try container.encodeIfPresent(id, forKey: .id)
        try container.encodeIfPresent(via, forKey: .via)
    }
}

/// `POST /v1/sessions/{id}/approvals/{approval id}`
public struct ApprovalDecision: Codable, Equatable, Sendable {
    public var allow: Bool

    public init(allow: Bool) { self.allow = allow }
}

/// `PUT /v1/sessions/{id}/auto-approve`
public struct AutoApproveRequest: Codable, Equatable, Sendable {
    public var enabled: Bool

    public init(enabled: Bool) { self.enabled = enabled }
}

/// `PUT /v1/sessions/{id}/model`: the model the character runs on from now
/// on, or `nil` for the one the agents file gives it.
public struct ModelChoiceRequest: Codable, Equatable, Sendable {
    public var model: ClaudeModel?

    public init(model: ClaudeModel?) { self.model = model }

    enum CodingKeys: String, CodingKey {
        case model
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let name = try container.decodeIfPresent(String.self, forKey: .model) else {
            model = nil
            return
        }
        guard let model = ClaudeModel(rawValue: name) else {
            throw DecodingError.dataCorruptedError(
                forKey: .model,
                in: container,
                debugDescription: "\"\(name)\" isn't one of the models a character can run on: \(ClaudeModel.names)."
            )
        }
        self.model = model
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // Said even when it's nil, which means the agents file's.
        try container.encode(model, forKey: .model)
    }
}

/// What `POST /v1/sessions/{id}/messages` answers with (`202`): which
/// message it made of what was sent, and the conversation it is in. Older
/// servers answer with nothing, so a client reads it if it is there.
public struct SentMessage: Codable, Equatable, Sendable {
    /// The message's id: the one the sender chose, or the one the server
    /// made. Left out for files sent with no text, which make no message.
    public var messageID: String?
    public var conversationID: String?

    public init(messageID: String? = nil, conversationID: String? = nil) {
        self.messageID = messageID
        self.conversationID = conversationID
    }

    enum CodingKeys: String, CodingKey {
        case messageID = "message_id"
        case conversationID = "conversation_id"
    }
}

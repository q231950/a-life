import ALifeClient
import Foundation

/// Words heard from you, as the listener makes them out.
///
/// A guess is what the listener makes of what you're saying while you say
/// it, and can still change: each guess takes the place of the one before.
/// Settled words are final, and follow whatever was settled before them.
public struct Heard: Equatable, Sendable {
    /// The words.
    public let text: String
    /// Whether they are final, rather than a guess that can still change.
    public let isSettled: Bool

    public init(_ text: String, isSettled: Bool) {
        self.text = text
        self.isSettled = isSettled
    }
}

/// Why the listener can't listen.
public enum SpeechListeningError: Error, Equatable, Sendable {
    /// You said no to the microphone or to speech recognition, or haven't
    /// been asked and can't be.
    case notAllowed
    /// Listening can't be done here, and why: no microphone, or no speech
    /// recognition for the device's language.
    case unavailable(String)

    /// What to say about it, out loud and on the talk bar.
    public var explanation: String {
        switch self {
        case .notAllowed:
            return "a*life isn't allowed to listen. You can let it in Settings."
        case .unavailable(let reason):
            return "a*life can't listen here: \(reason)"
        }
    }
}

/// The microphone, and what it hears: how the voice conversation hears you.
/// The app's turns what you say into text on the device; the tests and
/// previews use a scripted one that "hears" what they give it.
@MainActor
public protocol SpeechListening: AnyObject {
    /// Starts listening, asking for permission the first time, and gives
    /// what it hears, as it hears it, until `stop()`, or until something
    /// else takes the microphone for good. `names` are the characters'
    /// names, for it to know when it hears one. Throws a
    /// `SpeechListeningError` if it can't listen.
    func start(names: [String]) async throws -> AsyncStream<Heard>
    /// Stops listening, and ends what `start(names:)` gave.
    func stop()
    /// How loud the microphone is now, from 0 for silence to 1, for the
    /// talk bar's meter.
    var level: Float { get }
    /// Whether it can hear you while a character speaks, as with
    /// headphones, so you can speak over it. On the built-in speaker it
    /// hears only what is said loudly enough over the voices, such as
    /// "stop", so a character isn't cut off by its own voice.
    var hearsOverSpeech: Bool { get }
}

/// Where the voices the characters speak in have got to.
public enum VoiceModelState: Equatable, Sendable {
    /// Not looked for yet.
    case off
    /// Being fetched from the server, this far along (0 to 1).
    case downloading(Double)
    /// Being got ready, which takes longer the first time.
    case loading
    /// Ready to speak.
    case ready
    /// Not there to speak with, and why.
    case unavailable(String)
}

/// Whether the characters' voices are ready, and fetching them if they
/// aren't. Until they are, a voice conversation still listens and sends,
/// but says nothing: the replies are in the conversation.
@MainActor
public protocol VoiceModelStatus: AnyObject {
    /// Where the voices have got to.
    var voiceModelState: VoiceModelState { get }
    /// Fetches the voices from `server` if this device hasn't got them, and
    /// gets them ready.
    func fetchVoices(from server: ALifeServerClient?)
}

extension VoiceModelStatus {
    /// Whether the voices are ready to speak.
    public var areVoicesReady: Bool {
        voiceModelState == .ready
    }

    /// What the talk bar says about the voices while they aren't ready, or
    /// `nil` once they are.
    public var voicesNote: String? {
        switch voiceModelState {
        case .ready: return nil
        case .downloading(let done): return "Fetching the voices (\(Int((done * 100).rounded()))%): replies are in the conversation"
        case .loading: return "Getting the voices ready: replies are in the conversation"
        case .off, .unavailable: return "Voices aren't ready yet: replies are in the conversation"
        }
    }
}

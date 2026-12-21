import ALifeClient
import ALifeVoice
import Foundation

/// A `SpeechListening` with no microphone: it "hears" what it is told to,
/// as the scripts of tests and previews say. For tests and previews only.
@MainActor
public final class ScriptedListener: SpeechListening {
    /// Whether it is listening: started and not stopped since.
    public private(set) var isListening = false
    /// How many times it was started.
    public private(set) var starts = 0
    /// The characters' names it was given when last started.
    public private(set) var names: [String] = []
    /// Why it can't listen, if it can't: `start(names:)` throws it.
    public var refusal: SpeechListeningError?
    public var level: Float = 0
    public var hearsOverSpeech: Bool
    private var continuation: AsyncStream<Heard>.Continuation?

    /// `hearsOverSpeech` is whether it can hear you while a character
    /// speaks, as with headphones.
    public init(hearsOverSpeech: Bool = false) {
        self.hearsOverSpeech = hearsOverSpeech
    }

    public func start(names: [String]) async throws -> AsyncStream<Heard> {
        if let refusal { throw refusal }
        continuation?.finish()
        starts += 1
        self.names = names
        isListening = true
        let (stream, continuation) = AsyncStream.makeStream(of: Heard.self)
        self.continuation = continuation
        return stream
    }

    public func stop() {
        isListening = false
        continuation?.finish()
        continuation = nil
    }

    /// Hears `text`, settled, as if you had said it.
    public func hear(_ text: String) {
        continuation?.yield(Heard(text, isSettled: true))
    }

    /// Hears `text` as a guess, as while you're still saying it.
    public func guess(_ text: String) {
        continuation?.yield(Heard(text, isSettled: false))
    }

    /// Stops hearing anything, as when something else takes the microphone
    /// for good.
    public func loseTheMicrophone() {
        isListening = false
        continuation?.finish()
        continuation = nil
    }
}

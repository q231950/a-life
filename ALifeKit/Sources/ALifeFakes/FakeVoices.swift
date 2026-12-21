import ALifeClient
import ALifeVoice
import Observation

/// A `VoiceModelStatus` that is wherever it is told to be, and writes down
/// when it was asked to fetch the voices. For tests and previews only.
@MainActor
@Observable
public final class FakeVoices: VoiceModelStatus {
    public var voiceModelState: VoiceModelState
    /// How many times it was asked to fetch the voices.
    public private(set) var fetches = 0

    public init(_ state: VoiceModelState = .ready) {
        voiceModelState = state
    }

    public func fetchVoices(from server: ALifeServerClient?) {
        fetches += 1
    }
}

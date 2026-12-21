import ALifeClient

/// A `SpeechEngine` that says nothing: it writes each line down, and
/// finishes it when told to, or when stopped. For tests and previews only.
@MainActor
public final class RecordingSpeechEngine: SpeechEngine {
    /// Each line it was asked to say, in order, with the voice.
    public private(set) var said: [(text: String, voice: Int)] = []
    /// How many times it was stopped.
    public private(set) var stops = 0
    private var saying: CheckedContinuation<Void, Never>?

    public init() {}

    /// Whether it is in the middle of a line.
    public var isSaying: Bool { saying != nil }

    public func say(_ text: String, voice: Int) async {
        said.append((text, voice))
        await withCheckedContinuation { saying = $0 }
    }

    public func stop() {
        stops += 1
        finishLine()
    }

    /// Finishes the line being said, as if it had been said to the end.
    public func finishLine() {
        saying?.resume()
        saying = nil
    }
}

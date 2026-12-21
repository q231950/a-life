import ALifeClient
import ALifeVoice
import AVFoundation
import Foundation
import Observation
import Speech

/// Where the speech recognition model for the device's language has got to.
public enum SpeechModelState: Equatable, Sendable {
    /// Not looked for yet.
    case unknown
    /// Not on this device yet: it is fetched the first time you talk, or
    /// from Settings.
    case notDownloaded
    /// Being fetched, this far along (0 to 1).
    case downloading(Double)
    /// On this device, ready to listen.
    case ready
    /// Not there to listen with, and why.
    case unavailable(String)
}

/// The microphone, and what it hears, on this device: how a voice
/// conversation hears you. What you say is turned into text by
/// SpeechAnalyzer on the device and goes nowhere else; only the message you
/// send leaves it.
///
/// A `SpeechTranscriber` in the device's language does the listening, with
/// its guesses as you speak, or, where it isn't available, a
/// `DictationTranscriber`, and a `SpeechDetector` beside it, so silence
/// isn't transcribed. The characters' names are handed to it, so
/// "Conservationist" and "Engineer II" are heard as names. Its model is
/// fetched once, the first time it is needed (`prepareModel()`).
///
/// It draws only what changed: its `level` is the one thing observed while
/// you speak, brought up to date at most `levelsPerSecond`, and guesses at
/// what you're saying are passed on at most `guessesPerSecond`; settled
/// words always go at once.
@MainActor
@Observable
public final class SpeechInput: SpeechListening {
    /// How often, at most, the level is brought up to date.
    public static let levelsPerSecond = 20.0
    /// How often, at most, a new guess at what you're saying is passed on.
    public static let guessesPerSecond = 10.0

    /// How loud the microphone is now, from 0 for silence to 1.
    public private(set) var level: Float = 0
    /// Whether what is said goes to headphones, so you can speak over it.
    /// On a Mac it is taken to come from speakers, which the microphone
    /// hears.
    public private(set) var hearsOverSpeech = false
    /// Where the speech recognition model has got to.
    public private(set) var modelState = SpeechModelState.unknown

    /// The voices, which play in the listening audio session while the
    /// microphone is on.
    @ObservationIgnored private let voices: Voices?
    @ObservationIgnored private var listening: Listening?
    @ObservationIgnored private var heard: AsyncStream<Heard>.Continuation?
    /// When a guess was last passed on.
    @ObservationIgnored private var lastGuessAt: ContinuousClock.Instant?
    /// The newest guess, held back until it is time to pass one on.
    @ObservationIgnored private var heldGuess: String?
    @ObservationIgnored private var guessLater: Task<Void, Never>?
    /// Following what happens to the device's sound while listening.
    @ObservationIgnored private var watching: [Task<Void, Never>] = []

    /// What one go at listening is made of, from `start(names:)` to
    /// `stop()`.
    private final class Listening {
        let engine = AVAudioEngine()
        let analyzer: SpeechAnalyzer
        let input: AsyncStream<AnalyzerInput>.Continuation
        /// The format the analyser takes the microphone's sound in.
        let format: AVAudioFormat
        var results: Task<Void, Never>?

        init(analyzer: SpeechAnalyzer, input: AsyncStream<AnalyzerInput>.Continuation, format: AVAudioFormat) {
            self.analyzer = analyzer
            self.input = input
            self.format = format
        }
    }

    /// `voices` are the characters' voices, which learn when the microphone
    /// is on, so they play without cutting it off.
    public init(voices: Voices? = nil) {
        self.voices = voices
    }

    // MARK: SpeechListening

    public func start(names: [String]) async throws -> AsyncStream<Heard> {
        stop()
        guard await Self.mayUseMicrophone() else { throw SpeechListeningError.notAllowed }
        let transcription = try await Self.transcription()
        try await prepareModel(for: transcription)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: transcription.modules) else {
            throw SpeechListeningError.unavailable("speech recognition takes no sound this device can give it.")
        }
        #if os(iOS)
        do {
            try AudioSessionMode.listening()
        } catch {
            throw SpeechListeningError.unavailable("the microphone can't be turned on (\(error.localizedDescription)).")
        }
        hearsOverSpeech = AudioSessionMode.playsToHeadphones
        #endif
        voices?.isListening = true

        let analyzer = SpeechAnalyzer(modules: transcription.modules)
        if !names.isEmpty {
            var context = AnalysisContext()
            context.contextualStrings[.general] = names
            // Names heard less well are better than not listening at all.
            try? await analyzer.setContext(context)
        }
        let (inputs, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let listening = Listening(analyzer: analyzer, input: input, format: format)
        do {
            try await analyzer.start(inputSequence: inputs)
            try connectMicrophone(to: listening)
        } catch {
            input.finish()
            listening.engine.stop()
            try? await analyzer.cancelAndFinishNow()
            doneWithTheSession()
            throw (error as? SpeechListeningError)
                ?? SpeechListeningError.unavailable("listening didn't start (\(error.localizedDescription)).")
        }
        self.listening = listening
        let (stream, heard) = AsyncStream.makeStream(of: Heard.self)
        self.heard = heard
        listening.results = follow(transcription)
        watchTheSound()
        return stream
    }

    public func stop() {
        guessLater?.cancel()
        guessLater = nil
        heldGuess = nil
        lastGuessAt = nil
        heard?.finish()
        heard = nil
        for task in watching { task.cancel() }
        watching = []
        guard let listening else { return }
        self.listening = nil
        listening.results?.cancel()
        listening.engine.inputNode.removeTap(onBus: 0)
        listening.engine.stop()
        listening.input.finish()
        let analyzer = listening.analyzer
        Task { try? await analyzer.cancelAndFinishNow() }
        if level != 0 { level = 0 }
        doneWithTheSession()
    }

    // MARK: The speech model

    /// Looks for the speech model for the device's language, and fetches it
    /// if `download` says so and it isn't on this device yet.
    public func prepareModel(download: Bool = true) async {
        do {
            let transcription = try await Self.transcription()
            if download {
                try await prepareModel(for: transcription)
            } else if try await AssetInventory.assetInstallationRequest(supporting: transcription.modules) == nil {
                modelState = .ready
            } else if modelState == .unknown {
                modelState = .notDownloaded
            }
        } catch let error as SpeechListeningError {
            if case .unavailable(let reason) = error, case .unknown = modelState {
                modelState = .unavailable(reason)
            }
        } catch {
            modelState = .unavailable(error.localizedDescription)
        }
    }

    /// Fetches what `transcription` needs, unless it is on this device.
    private func prepareModel(for transcription: Transcription) async throws {
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: transcription.modules) {
                modelState = .downloading(0)
                let progress = request.progress
                let following = Task { [weak self] in
                    while !Task.isCancelled {
                        if case .downloading = self?.modelState {
                            self?.modelState = .downloading(progress.fractionCompleted)
                        }
                        try? await Task.sleep(for: .milliseconds(250))
                    }
                }
                defer { following.cancel() }
                try await request.downloadAndInstall()
            }
            modelState = .ready
        } catch {
            modelState = .unavailable("The speech model didn't download: \(error.localizedDescription)")
            throw SpeechListeningError.unavailable("the speech model for your language didn't download.")
        }
    }

    // MARK: Transcribing

    /// What turns your words into text: a transcriber, with a detector of
    /// speech beside it.
    private struct Transcription {
        enum Transcriber {
            case speech(SpeechTranscriber)
            case dictation(DictationTranscriber)
        }

        let transcriber: Transcriber
        let detector = SpeechDetector(detectionOptions: SpeechDetector.DetectionOptions(sensitivityLevel: .medium), reportResults: false)

        var modules: [any SpeechModule] {
            switch transcriber {
            case .speech(let transcriber): return [transcriber, detector]
            case .dictation(let transcriber): return [transcriber, detector]
            }
        }
    }

    /// A `SpeechTranscriber` in the device's language, with guesses, or a
    /// `DictationTranscriber`, which is on more devices.
    private static func transcription() async throws -> Transcription {
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) {
            return Transcription(transcriber: .speech(SpeechTranscriber(
                locale: locale,
                transcriptionOptions: [],
                reportingOptions: [.volatileResults],
                attributeOptions: []
            )))
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: .current) {
            return Transcription(transcriber: .dictation(DictationTranscriber(
                locale: locale,
                contentHints: [],
                transcriptionOptions: [.punctuation],
                reportingOptions: [.volatileResults],
                attributeOptions: []
            )))
        }
        let language = Locale.current.localizedString(forIdentifier: Locale.current.identifier) ?? "your language"
        throw SpeechListeningError.unavailable("there's no speech recognition for \(language) on this device.")
    }

    /// Passes on what `transcription` makes of what you say, until it ends;
    /// if it ends by itself, listening is over.
    private func follow(_ transcription: Transcription) -> Task<Void, Never> {
        Task { [weak self] in
            do {
                switch transcription.transcriber {
                case .speech(let transcriber):
                    for try await result in transcriber.results {
                        self?.take(String(result.text.characters), settled: result.isFinal)
                    }
                case .dictation(let transcriber):
                    for try await result in transcriber.results {
                        self?.take(String(result.text.characters), settled: result.isFinal)
                    }
                }
            } catch {
                // Ended by stopping, or it can't carry on: either way it's over.
            }
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    /// Passes on what was heard: settled words at once, and a guess only if
    /// one hasn't gone in the last moment; otherwise the newest guess goes
    /// once that moment is up.
    private func take(_ text: String, settled: Bool) {
        guard let heard else { return }
        if settled {
            guessLater?.cancel()
            guessLater = nil
            heldGuess = nil
            lastGuessAt = nil
            heard.yield(Heard(text, isSettled: true))
            return
        }
        let now = ContinuousClock.now
        let gap = Duration.seconds(1 / Self.guessesPerSecond)
        if let last = lastGuessAt, now - last < gap {
            heldGuess = text
            if guessLater == nil {
                guessLater = Task { [weak self] in
                    try? await Task.sleep(until: last + gap, clock: .continuous)
                    guard !Task.isCancelled else { return }
                    self?.passOnHeldGuess()
                }
            }
            return
        }
        lastGuessAt = now
        heard.yield(Heard(text, isSettled: false))
    }

    private func passOnHeldGuess() {
        guessLater = nil
        guard let text = heldGuess else { return }
        heldGuess = nil
        lastGuessAt = .now
        heard?.yield(Heard(text, isSettled: false))
    }

    // MARK: The microphone

    /// Whether a*life may use the microphone, asking the first time.
    private static func mayUseMicrophone() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    /// Takes the microphone's sound, as it is now, into `listening`'s
    /// analyser, converted to its format, and starts the engine. Done again
    /// when the device's sound changes under it.
    private func connectMicrophone(to listening: Listening) throws {
        let microphone = listening.engine.inputNode
        microphone.removeTap(onBus: 0)
        let format = microphone.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw SpeechListeningError.unavailable("there's no microphone.")
        }
        guard let converter = AVAudioConverter(from: format, to: listening.format) else {
            throw SpeechListeningError.unavailable("the microphone's sound can't be made into what speech recognition takes.")
        }
        let meter = LevelMeter(every: 1 / Self.levelsPerSecond) { [weak self] level in
            Task { @MainActor in self?.show(level) }
        }
        microphone.installTap(
            onBus: 0, bufferSize: 4096, format: format,
            block: Self.tap(converter: converter, to: listening.format, input: listening.input, meter: meter)
        )
        listening.engine.prepare()
        try listening.engine.start()
    }

    private func show(_ level: Float) {
        guard listening != nil, abs(level - self.level) >= 0.01 else { return }
        self.level = level
    }

    /// What the microphone's tap does with each buffer, on the audio
    /// thread: measures it, now and then, and hands it to the analyser.
    private nonisolated static func tap(
        converter: AVAudioConverter,
        to format: AVAudioFormat,
        input: AsyncStream<AnalyzerInput>.Continuation,
        meter: LevelMeter
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            meter.take(buffer)
            if let converted = convert(buffer, with: converter, to: format) {
                input.yield(AnalyzerInput(buffer: converted))
            }
        }
    }

    /// `buffer` in `format`, or `nil` if it couldn't be converted.
    private nonisolated static func convert(
        _ buffer: AVAudioPCMBuffer,
        with converter: AVAudioConverter,
        to format: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        let given = Given()
        var error: NSError?
        let status = converter.convert(to: converted, error: &error) { _, inputStatus in
            if given.isGiven {
                inputStatus.pointee = .noDataNow
                return nil
            }
            given.isGiven = true
            inputStatus.pointee = .haveData
            return buffer
        }
        return status == .error || converted.frameLength == 0 ? nil : converted
    }

    /// Whether the converter has had the one buffer it is given.
    private final class Given: @unchecked Sendable {
        var isGiven = false
    }

    // MARK: The device's sound

    /// Follows what happens to the device's sound while listening: the
    /// engine's set-up changing (a new microphone, headphones in or out), and
    /// on iOS, interruptions and the route.
    private func watchTheSound() {
        let center = NotificationCenter.default
        watching.append(Task { [weak self] in
            for await note in center.notifications(named: .AVAudioEngineConfigurationChange) {
                self?.engineChanged(note.object as AnyObject?)
            }
        })
        #if os(iOS)
        watching.append(Task { [weak self] in
            for await note in center.notifications(named: AVAudioSession.interruptionNotification) {
                let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init(rawValue:))
                let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init(rawValue:))
                self?.interrupted(type, options: options ?? [])
            }
        })
        watching.append(Task { [weak self] in
            for await _ in center.notifications(named: AVAudioSession.routeChangeNotification) {
                self?.routeChanged()
            }
        })
        #endif
    }

    /// The engine stopped because the device's sound changed under it: it
    /// starts again with the microphone as it is now, or listening is over.
    private func engineChanged(_ engine: AnyObject?) {
        guard let listening, engine === listening.engine else { return }
        do {
            try connectMicrophone(to: listening)
        } catch {
            stop()
        }
    }

    #if os(iOS)
    /// A phone call, Siri or another app took the sound: listening pauses,
    /// and picks up again afterwards if the system says it may, and is over
    /// otherwise.
    private func interrupted(_ type: AVAudioSession.InterruptionType?, options: AVAudioSession.InterruptionOptions) {
        guard let listening else { return }
        switch type {
        case .began?:
            listening.engine.pause()
        case .ended?:
            guard options.contains(.shouldResume) else {
                stop()
                return
            }
            do {
                try AudioSessionMode.listening()
                try connectMicrophone(to: listening)
            } catch {
                stop()
            }
        default:
            break
        }
    }

    /// Headphones in or out: you can speak over the voices with them, and
    /// not without.
    private func routeChanged() {
        let hears = AudioSessionMode.playsToHeadphones
        if hearsOverSpeech != hears { hearsOverSpeech = hears }
    }
    #endif

    /// The microphone is off: the voices play as they did before.
    private func doneWithTheSession() {
        voices?.isListening = false
        #if os(iOS)
        AudioSessionMode.doneListening()
        #endif
    }
}

/// Measures the microphone's level on the audio thread, at most once every
/// `interval` seconds, and reports it, from 0 for silence to 1.
private final class LevelMeter: @unchecked Sendable {
    private let interval: Double
    private let report: @Sendable (Float) -> Void
    private let lock = NSLock()
    private var last = 0.0

    init(every interval: Double, report: @escaping @Sendable (Float) -> Void) {
        self.interval = interval
        self.report = report
    }

    func take(_ buffer: AVAudioPCMBuffer) {
        let now = ProcessInfo.processInfo.systemUptime
        let isDue = lock.withLock {
            guard now - last >= interval else { return false }
            last = now
            return true
        }
        guard isDue, let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        let count = Int(buffer.frameLength)
        var sum: Float = 0
        for index in 0..<count {
            sum += samples[index] * samples[index]
        }
        let decibels = 20 * log10(max((sum / Float(count)).squareRoot(), 0.000_001))
        // From -50 dB, about a quiet room, to 0.
        report(min(max((decibels + 50) / 50, 0), 1))
    }
}

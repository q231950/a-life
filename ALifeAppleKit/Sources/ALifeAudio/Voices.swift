import ALifeClient
import ALifeVoice
#if os(iOS)
import AVFoundation
#endif
import CryptoKit
import Foundation
import Observation
import PhononTTS

/// The characters' voices: Phonon text to speech, on this device. The
/// model comes from the server, which offers it for the app to download
/// once (see Voices in a-life-server/README.md), and is kept in
/// Application Support from then on. It is the `SpeechEngine` the
/// `Narrator` speaks through, and tells a voice conversation whether the
/// voices are ready (`VoiceModelStatus`).
@MainActor
@Observable
public final class Voices: SpeechEngine, VoiceModelStatus {
    /// Where the voice model has got to.
    public private(set) var status = VoiceModelState.off
    /// The last line said out loud, if any has been since the app started.
    public private(set) var lastSaid: String?
    /// Why the last line wasn't said, if it wasn't.
    public private(set) var problem: String?
    /// Whether the microphone is on for a voice conversation (`SpeechInput`
    /// sets it), so each line is played in the listening audio session
    /// rather than setting it back to playback only, which would cut the
    /// microphone off.
    @ObservationIgnored public var isListening = false

    public init() {}

    /// Voices from the model's catalogue that sound like ordinary people, in
    /// the order they're handed out to the characters. Any others the model
    /// has come after them.
    private static let preferred = [
        "Maeve", "Edwin", "Juniper", "Hugh", "Freya", "Miles", "Imogen", "Teddy", "Delia", "Trevor",
    ]

    @ObservationIgnored private var tts: Phonon?
    @ObservationIgnored private var player: PhononPlayer?
    @ObservationIgnored private var voiceNames: [String] = []
    @ObservationIgnored private var playback: Task<Void, Never>?
    @ObservationIgnored private var loading: Task<Void, Never>?

    /// Fetches the model from `server`, with its access token, unless this device has it already,
    /// and loads it. Once loaded, it stays loaded.
    public func load(from server: ALifeServerClient?) {
        guard tts == nil, loading == nil else { return }
        loading = Task {
            await prepare(from: server)
            loading = nil
        }
    }

    private func prepare(from server: ALifeServerClient?) async {
        var models: URL?
        if let server {
            status = .downloading(0)
            do {
                models = try await VoiceModelDownload.run(from: server) { [weak self] fraction in
                    Task { @MainActor in
                        if case .downloading = self?.status { self?.status = .downloading(fraction) }
                    }
                }
            } catch {
                // A model fetched before still does, if the server is away.
                if !PhononModels.isInstalled() {
                    status = .unavailable("The server has no voice model to download (\(Self.describe(error))).")
                    return
                }
            }
        }
        if models == nil, PhononModels.isInstalled() {
            models = PhononModels.defaultDirectory
        }
        guard let models else {
            status = .unavailable("There's no server to download the voice model from.")
            return
        }

        status = .loading
        do {
            let tts: Phonon
            do {
                tts = try await Phonon.load(models: models, language: .english)
            } catch {
                // Slower, but there's a CPU on every device, if the Neural
                // Engine won't take the model.
                tts = try await Phonon.load(models: models, language: .english, computeUnit: .cpu)
            }
            // Made now, so a device that can't play sound says so at once.
            _ = try freshPlayer()
            voiceNames = Self.preferred.filter(tts.voices.contains) + tts.voices.filter { !Self.preferred.contains($0) }
            self.tts = tts
            status = .ready
        } catch {
            status = .unavailable("The voice model didn't load: \(Self.describe(error))")
        }
    }

    /// What went wrong, in Phonon's own words where it has some.
    private static func describe(_ error: Error) -> String {
        (error as? PhononError)?.description ?? error.localizedDescription
    }

    // MARK: VoiceModelStatus

    public var voiceModelState: VoiceModelState {
        status
    }

    public func fetchVoices(from server: ALifeServerClient?) {
        load(from: server)
    }

    // MARK: SpeechEngine

    public func say(_ text: String, voice: Int) async {
        guard let tts, !voiceNames.isEmpty else { return }
        let name = voiceNames[voice % voiceNames.count]
        let playback = Task {
            do {
                let player = try freshPlayer()
                if tts.voice != name { try await tts.setVoice(name) }
                var seconds = 0.0
                let started = ContinuousClock.now
                for try await chunk in tts.stream(text) {
                    player.enqueue(chunk)
                    seconds += Double(chunk.count) / Phonon.sampleRate
                }
                // Speech is made much faster than it plays: wait for the
                // last of it to be heard before the next line.
                try await Task.sleep(until: started + .seconds(seconds), clock: .continuous)
                lastSaid = text
                problem = nil
            } catch {
                // Stopped, which is no problem, or the line couldn't be
                // said; either way, on to the next.
                if !Task.isCancelled, !(error is CancellationError) {
                    problem = "The last line wasn't said: \(Self.describe(error))"
                }
            }
        }
        self.playback = playback
        await playback.value
        if self.playback == playback { self.playback = nil }
    }

    /// A new player for the next line, with the device's audio woken up for
    /// it. On iOS, the system stops a player's audio engine whenever the
    /// app's sound is interrupted or rerouted (a call, Siri, headphones,
    /// going to the background, RealityKit setting up its own sound), and a
    /// stopped one plays nothing without a word, so each line starts afresh.
    private func freshPlayer() throws -> PhononPlayer {
        #if os(iOS)
        if isListening {
            // The microphone is on: the session stays as listening set it.
            try AudioSessionMode.activate()
        } else {
            try AudioSessionMode.speaking()
        }
        #endif
        player = nil // the old one's engine stops before the new one's starts
        let player = try PhononPlayer(configureSession: false)
        self.player = player
        return player
    }

    public func stop() {
        playback?.cancel()
        playback = nil
        player?.stop()
    }
}

/// Fetches the voice model from the server with the access token, which
/// `PhononModels.download(from:)` can't send: it reads through
/// `URLSession.shared` and takes only an address. Otherwise it does what
/// that does: every file is checked against the size and SHA-256 that
/// `bundle.json` lists, a download that stops resumes from the files that are
/// in, and the model only replaces an installed one once every file is.
private enum VoiceModelDownload {
    struct Manifest: Decodable {
        struct File: Decodable {
            let path: String
            let size: Int
            let sha256: String
        }
        let built: Int
        let files: [File]
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ description: String) { errorDescription = description }
    }

    static func manifest(at directory: URL) -> Manifest? {
        (try? Data(contentsOf: directory.appending(path: "bundle.json")))
            .flatMap { try? JSONDecoder().decode(Manifest.self, from: $0) }
    }

    static func run(
        from client: ALifeServerClient,
        to directory: URL = PhononModels.defaultDirectory,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let fileManager = FileManager.default
        let (data, response) = try await URLSession.shared.data(for: client.voiceModelRequest("bundle.json"))
        try check(response, "bundle.json")
        let want = try JSONDecoder().decode(Manifest.self, from: data)
        if PhononModels.isInstalled(at: directory), manifest(at: directory)?.built == want.built {
            progress(1)
            return directory
        }
        // Staged beside the destination, so the last move is a rename.
        let staging = directory.deletingLastPathComponent()
            .appending(path: "\(directory.lastPathComponent).partial-\(want.built)")
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        let total = Double(max(want.files.reduce(0) { $0 + $1.size }, 1))
        var done = 0.0
        for file in want.files {
            let destination = staging.appending(path: file.path)
            if !matches(destination, file) {
                let before = done
                let (temporary, response) = try await URLSession.shared.download(
                    for: client.voiceModelRequest(file.path),
                    delegate: BytesDone { progress((before + Double($0)) / total) }
                )
                try check(response, file.path)
                guard matches(temporary, file) else {
                    try? fileManager.removeItem(at: temporary)
                    throw Failure("\(file.path) does not match its size or SHA-256")
                }
                try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fileManager.removeItem(at: destination)
                try fileManager.moveItem(at: temporary, to: destination)
            }
            done += Double(file.size)
            progress(done / total)
        }
        try data.write(to: staging.appending(path: "bundle.json"))
        try? fileManager.removeItem(at: directory)
        try fileManager.moveItem(at: staging, to: directory)
        var kept = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true // as Phonon's own download does
        try? kept.setResourceValues(values)
        return directory
    }

    private static func check(_ response: URLResponse, _ what: String) throws {
        guard let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) else { return }
        if http.statusCode == 401 { throw Failure("\(what): the server needs its access token (HTTP 401)") }
        throw Failure("\(what): HTTP \(http.statusCode)")
    }

    private static func matches(_ url: URL, _ file: Manifest.File) -> Bool {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size == file.size,
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 8 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined() == file.sha256
    }

    /// Byte progress of one download.
    private final class BytesDone: NSObject, URLSessionDownloadDelegate, Sendable {
        let report: @Sendable (Int64) -> Void
        init(_ report: @escaping @Sendable (Int64) -> Void) { self.report = report }

        func urlSession(
            _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
            totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
        ) {
            report(totalBytesWritten)
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    }
}

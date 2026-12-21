import ALifeVoice
import AVFoundation
import Foundation
import MediaPlayer
import Observation

/// What a voice conversation sounds like besides the words, so it can be
/// followed without looking: a soft rising tone when it starts listening,
/// and again after each reply; a short one when what you said is held
/// before sending; a quiet tick while the character works; and a falling
/// one when it ends. The talk bar shows each of these too, so nothing
/// depends on hearing alone.
///
/// While a conversation is on, the headphones' play/pause stops whatever is
/// being said, as the talk bar's Stop speaking does.
///
/// It follows the `VoiceConversation` it is given from `start()`, and plays
/// through an engine of its own, made in code rather than from sound files.
@MainActor
public final class ConversationSounds {
    private let conversation: VoiceConversation
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    /// What the conversation was doing when last looked at.
    private var last = Moment(phase: .off, ticks: 0, isSpeaking: false)
    private var isFollowing = false
    private var headphones: Any?

    /// What the sounds go by.
    private struct Moment {
        let phase: VoiceConversation.Phase
        let ticks: Int
        let isSpeaking: Bool

        var isOn: Bool { phase != .off }
        var isHolding: Bool {
            if case .holding = phase { return true }
            return false
        }
    }

    /// The sounds of `conversation`, once `start()` is called.
    public init(following conversation: VoiceConversation) {
        self.conversation = conversation
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        player.volume = 0.3
    }

    /// Follows the conversation from now on.
    public func start() {
        guard !isFollowing else { return }
        isFollowing = true
        follow()
    }

    private func follow() {
        withObservationTracking {
            _ = conversation.phase
            _ = conversation.ticks
            _ = conversation.isSpeaking
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.follow() }
        }
        changed()
    }

    private func changed() {
        let now = Moment(phase: conversation.phase, ticks: conversation.ticks, isSpeaking: conversation.isSpeaking)
        defer { last = now }
        if now.isOn != last.isOn {
            if now.isOn {
                listenToHeadphones()
                play(Self.rising)
            } else {
                stopListeningToHeadphones()
                play(Self.falling)
            }
            return
        }
        guard now.isOn else { return }
        if now.isHolding, !last.isHolding {
            play(Self.held)
        } else if last.isSpeaking, !now.isSpeaking {
            // Its turn is over: yours again.
            play(Self.rising)
        } else if now.ticks > last.ticks {
            play(Self.tick)
        }
    }

    // MARK: Tones

    /// A tone: notes in turn, each a frequency in hertz for a time in
    /// seconds, at a loudness from 0 to 1.
    private typealias Tone = [(hertz: Double, seconds: Double, loudness: Float)]

    private static let rising: Tone = [(660, 0.09, 0.6), (880, 0.12, 0.6)]
    private static let falling: Tone = [(880, 0.09, 0.6), (587, 0.16, 0.6)]
    private static let held: Tone = [(990, 0.06, 0.5)]
    private static let tick: Tone = [(1_500, 0.02, 0.25)]

    private func play(_ tone: Tone) {
        guard let buffer = buffer(for: tone) else { return }
        do {
            if !engine.isRunning { try engine.start() }
            player.scheduleBuffer(buffer)
            if !player.isPlaying { player.play() }
        } catch {
            // No tone, then: the talk bar still shows what happened.
        }
    }

    /// `tone` as sound, each note eased in and out so it doesn't click.
    private func buffer(for tone: Tone) -> AVAudioPCMBuffer? {
        let rate = format.sampleRate
        let frames = tone.reduce(0) { $0 + Int($1.seconds * rate) }
        guard frames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let samples = buffer.floatChannelData?[0]
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        var index = 0
        for note in tone {
            let count = Int(note.seconds * rate)
            let ease = max(1, min(count / 4, Int(0.01 * rate)))
            for frame in 0..<count {
                let envelope = Float(min(frame, count - 1 - frame, ease)) / Float(ease)
                samples[index] = note.loudness * envelope * Float(sin(2 * .pi * note.hertz * Double(frame) / rate))
                index += 1
            }
        }
        return buffer
    }

    // MARK: The headphones' play/pause

    private func listenToHeadphones() {
        guard headphones == nil else { return }
        let command = MPRemoteCommandCenter.shared().togglePlayPauseCommand
        command.isEnabled = true
        headphones = command.addTarget(handler: Self.pressed { [weak self] in
            self?.conversation.stopSpeaking()
        })
        // The system sends the play/pause to whatever is playing now.
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [MPMediaItemPropertyTitle: "Talking in a*life"]
    }

    private func stopListeningToHeadphones() {
        guard let headphones else { return }
        MPRemoteCommandCenter.shared().togglePlayPauseCommand.removeTarget(headphones)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        self.headphones = nil
    }

    /// What a press of the play/pause does, whichever thread it comes on.
    private nonisolated static func pressed(
        _ action: @escaping @MainActor () -> Void
    ) -> (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        { _ in
            Task { @MainActor in action() }
            return .success
        }
    }
}

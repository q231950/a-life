#if os(iOS)
import AVFoundation

/// The app's two ways of using the device's sound on iOS: speaking only,
/// for the characters' voices on their own, and listening, while a voice
/// conversation has the microphone on. A Mac has no audio session: its
/// input and output are the system's chosen devices.
@MainActor
enum AudioSessionMode {
    /// Speaking only: played alongside whatever else is playing, rather than
    /// stopping it, and heard with the silent switch on.
    static func speaking() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio, options: .mixWithOthers)
        try session.setActive(true)
    }

    /// Listening as well as speaking: the microphone on, the voices from the
    /// speaker rather than the earpiece unless headphones are in, Bluetooth
    /// headsets and AirPods for both, and other apps' sound turned down
    /// rather than mixed in. Which mode suits best (`.voiceChat`, for its
    /// echo cancellation, or the default) is to be settled on a device.
    static func listening() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .default,
            options: [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP, .duckOthers]
        )
        try session.setActive(true)
    }

    /// Wakes the session as it is, for a line said while listening.
    static func activate() throws {
        try AVAudioSession.sharedInstance().setActive(true)
    }

    /// Done listening: back to speaking only, letting other apps' sound up
    /// again.
    static func doneListening() {
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? speaking()
    }

    /// Whether what is said goes to headphones of some kind, rather than
    /// the device's own speaker, so the microphone doesn't hear it.
    static var playsToHeadphones: Bool {
        let headphones: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { headphones.contains($0.portType) }
    }
}
#endif

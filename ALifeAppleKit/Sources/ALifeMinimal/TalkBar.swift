import ALifeClient
import ALifeSharedUI
import ALifeVoice
import SwiftUI

// Talking to the characters out loud, as Minimal shows it. Everything here
// reads `ALifeVoice`'s `VoiceConversation` and its protocols, never the
// platform's sound, which the app hands in: so it previews with a scripted
// listener, and would work in a front end with no microphone. The tones
// that go with it are the platform's too (`ConversationSounds`, in
// `ALifeAudio`).

extension EnvironmentValues {
    /// The microphone a voice conversation listens with, for the talk bar's
    /// level meter, or `nil` where there's none.
    @Entry public var speechListener: (any SpeechListening)? = nil
    /// Whether the characters' voices are ready, for the talk bar to say
    /// so while they aren't, or `nil` where there are none.
    @Entry public var voiceModelStatus: (any VoiceModelStatus)? = nil
}

/// What goes at the foot of a conversation, or of the list, for talking
/// out loud: the talk bar while a voice conversation is on, and, once one
/// couldn't start, why. With no voice conversation in the environment,
/// nothing.
struct TalkBarSlot: View {
    @Environment(VoiceConversation.self) private var voice: VoiceConversation?
    /// The conversation it is at the foot of, or `nil` for the list, where
    /// it shows while you're asked who you'd like to talk to.
    let sessionID: String?

    var body: some View {
        if let voice {
            if voice.phase != .off {
                if sessionID != nil || voice.partnerID == nil {
                    TalkBar()
                }
            } else if voice.problem != nil, sessionID != nil {
                TalkProblem()
            }
        }
    }
}

/// The talk bar, in place of the message field while a voice conversation
/// is on: how loud you are (`TalkLevelMeter`), who you're talking to and
/// where the conversation is in its turn, what you're saying as it is
/// heard, and End. Stop speaking while anything is said (Escape on a Mac),
/// and Cancel in the moment what you said is held before it is sent.
///
/// It reads nothing itself; each part is a view of its own reading only
/// what it shows, so the meter moving or a word heard draws that part
/// again, and nothing else.
struct TalkBar: View {
    var body: some View {
        let _ = Self.printChangesIfAsked()
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                TalkLevelMeter()
                VStack(alignment: .leading, spacing: 2) {
                    TalkState()
                    HeardWords()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                TalkBarButtons()
            }
            TalkNotes()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar, in: .rect(cornerRadius: 12))
        .padding(.horizontal)
        .padding(.bottom, 8)
    }
}

/// How loud the microphone is, in five small bars. It reads only the
/// listener's level, which the app's brings up to date at most 20 times a
/// second, so nothing else is drawn again as it moves.
struct TalkLevelMeter: View {
    @Environment(\.speechListener) private var listener

    /// How tall each bar is next to the loudest, from the middle out.
    private static let shape: [CGFloat] = [0.45, 0.75, 1, 0.75, 0.45]

    var body: some View {
        let level = CGFloat(listener?.level ?? 0)
        HStack(alignment: .center, spacing: 2) {
            ForEach(Self.shape.indices, id: \.self) { index in
                Capsule()
                    .fill(.tint)
                    .frame(width: 3, height: 4 + 16 * level * Self.shape[index])
            }
        }
        .frame(height: 20)
        .animation(.linear(duration: 0.05), value: level)
        .accessibilityHidden(true)
    }
}

/// Who you're talking to, and where the conversation is in its turn:
/// "Listening", "Builder is speaking", "Sending in a moment…", "Say yes or
/// no". It is the talk bar's accessibility value too.
struct TalkState: View {
    @Environment(VoiceConversation.self) private var voice
    @Environment(ServerConnection.self) private var server

    var body: some View {
        let _ = Self.printChangesIfAsked()
        let name = voice.partnerID.flatMap { server.session($0)?.name }
        VStack(alignment: .leading, spacing: 0) {
            Text(name.map { "Talking to \($0)" } ?? "Talk")
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
            Text(Self.state(voice.phase, isSpeaking: voice.isSpeaking, name: name))
                .scaledFont(.subheadline, weight: .semibold)
                .lineLimit(2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name.map { "Talking to \($0)" } ?? "Talking")
        .accessibilityValue(Self.state(voice.phase, isSpeaking: voice.isSpeaking, name: name))
    }

    /// Where the conversation is, in a few words.
    static func state(_ phase: VoiceConversation.Phase, isSpeaking: Bool, name: String?) -> String {
        switch phase {
        case .off:
            return "Not talking"
        case .choosing:
            return isSpeaking ? "Speaking" : "Who would you like to talk to?"
        case .listening:
            guard isSpeaking else { return "Listening" }
            return name.map { "\($0) is speaking" } ?? "Speaking"
        case .holding(let words):
            return "“\(words)”: sending in a moment"
        case .sending:
            return "Sending"
        case .asking(let question):
            switch question {
            case .approval: return "Allow it? Say yes or no"
            case .stop: return "Stop it? Say yes or no"
            case .call: return "Hear the call? Say yes or no"
            case .talkTo: return "Talk to them? Say yes or no"
            case .autoApprove: return "Say yes or no"
            }
        }
    }
}

/// What you're saying, as it is heard: the settled words, and after them,
/// fainter, what is still being guessed at. It reads only the words heard,
/// which the app's listener passes on at most ten times a second.
struct HeardWords: View {
    @Environment(VoiceConversation.self) private var voice

    var body: some View {
        let _ = Self.printChangesIfAsked()
        let heard = voice.heard
        if !heard.isEmpty {
            (Text(heard.settled) + Text(heard.settled.isEmpty ? "" : " ") + Text(heard.guess).foregroundStyle(.secondary))
                .scaledFont(.body)
                .lineLimit(3)
                .accessibilityLabel("Heard: \(heard.text)")
        }
    }
}

/// The talk bar's buttons: Cancel while what you said is held, Stop
/// speaking while anything is said, and End.
struct TalkBarButtons: View {
    @Environment(VoiceConversation.self) private var voice

    var body: some View {
        HStack(spacing: 8) {
            if case .holding = voice.phase {
                Button("Cancel", systemImage: "arrow.uturn.backward") {
                    voice.cancelHeld()
                }
                .help("Don't send what you said")
                .accessibilityHint("Takes back what you said before it is sent")
            }
            if voice.isSpeaking {
                Button("Stop speaking", systemImage: "speaker.slash") {
                    voice.stopSpeaking()
                }
                .keyboardShortcut(.escape, modifiers: [])
                .help("Stop speaking (Esc)")
                .accessibilityHint("Stops what is being said, without sending anything")
            }
            Button("End", systemImage: "xmark") {
                voice.end()
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .accessibilityHint("Stops listening, and ends talking out loud")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.bordered)
    }
}

/// What the talk bar says besides: that the voices aren't ready, so replies
/// are only in the conversation, with a button to fetch them; and what last
/// went wrong, such as a message that didn't send.
struct TalkNotes: View {
    @Environment(VoiceConversation.self) private var voice
    @Environment(\.voiceModelStatus) private var voices
    @Environment(ServerConnection.self) private var server

    var body: some View {
        if let voices, let note = voices.voicesNote {
            HStack {
                Label(note, systemImage: "speaker.badge.exclamationmark")
                Spacer()
                switch voices.voiceModelState {
                case .off, .unavailable:
                    Button("Fetch the voices") { voices.fetchVoices(from: server.serverClient) }
                        .buttonStyle(.borderless)
                default:
                    EmptyView()
                }
            }
            .scaledFont(.footnote)
            .foregroundStyle(.secondary)
        }
        if let problem = voice.problem {
            HStack {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Spacer()
                Button("Dismiss", systemImage: "xmark.circle.fill") { voice.dismissProblem() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
            .scaledFont(.footnote)
        }
    }
}

/// Why a voice conversation couldn't start, such as the microphone not
/// being allowed, with the way to the system's settings to allow it.
/// Replies can still be read aloud without it.
struct TalkProblem: View {
    @Environment(VoiceConversation.self) private var voice
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let problem = voice.problem {
            HStack(spacing: 8) {
                Label(problem, systemImage: "mic.slash")
                    .scaledFont(.footnote)
                Spacer()
                if let settings = Self.privacySettings {
                    Button("Settings") { openURL(settings) }
                        .buttonStyle(.bordered)
                }
                Button("Dismiss", systemImage: "xmark.circle.fill") { voice.dismissProblem() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar, in: .rect(cornerRadius: 12))
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }

    /// Where the microphone is allowed: the app's own page in Settings on
    /// an iPhone and iPad, Privacy & Security's microphone on a Mac.
    private static var privacySettings: URL? {
        #if os(macOS)
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        #else
        URL(string: "app-settings:")
        #endif
    }
}

// MARK: Talk buttons

/// Talk, in a conversation's toolbar: starts talking out loud with its
/// character, or moves a voice conversation on with someone else over to
/// it; while talking to it, ends. ⌘T. Not there without a voice
/// conversation in the environment.
struct TalkButton: View {
    @Environment(VoiceConversation.self) private var voice: VoiceConversation?
    let session: AgentSession

    var body: some View {
        if let voice {
            let isTalking = voice.partnerID == session.id
            Button(isTalking ? "End" : "Talk", systemImage: isTalking ? "waveform.slash" : "waveform") {
                if isTalking {
                    voice.end()
                } else {
                    Task { await voice.start(with: session.id) }
                }
            }
            .keyboardShortcut("t", modifiers: .command)
            .help(isTalking ? "Stop talking to \(session.name) (⌘T)" : "Talk to \(session.name) out loud (⌘T)")
            .accessibilityLabel(isTalking ? "End talking to \(session.name)" : "Talk to \(session.name)")
            .accessibilityHint(isTalking ? "Stops listening" : "Listens to you, and says \(session.name)'s replies out loud")
            .accessibilityInputLabels([isTalking ? "End" : "Talk"])
        }
    }
}

/// Talk, in the list's toolbar: talking out loud with nobody picked, which
/// asks who you'd like to talk to and listens for a name, hands-free. While
/// talking to anyone, ends. Not there without a voice conversation in the
/// environment.
struct HandsFreeTalkButton: View {
    @Environment(VoiceConversation.self) private var voice: VoiceConversation?

    var body: some View {
        if let voice {
            let isOn = voice.phase != .off
            Button(isOn ? "End" : "Talk", systemImage: isOn ? "waveform.slash" : "waveform.circle") {
                if isOn {
                    voice.end()
                } else {
                    Task { await voice.start() }
                }
            }
            .help(isOn ? "Stop talking out loud" : "Talk out loud, hands-free")
            .accessibilityLabel(isOn ? "End talking" : "Talk hands-free")
            .accessibilityHint(isOn ? "Stops listening" : "Asks who you'd like to talk to, and listens for a name")
            .accessibilityInputLabels([isOn ? "End" : "Talk"])
        }
    }
}

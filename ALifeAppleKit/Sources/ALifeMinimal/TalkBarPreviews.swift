import ALifeClient
import ALifeFakes
import ALifeSharedUI
import ALifeVoice
import SwiftUI

// The talk bar in each of its states, with ALifeFakes' scripted listener
// "hearing" what the preview says, and no microphone, voices or server
// behind it. Only previews go in a *Previews.swift file: it is the one kind
// of file in the package that may import ALifeFakes
// (scripts/check-module-boundaries.sh).

/// What a talk bar preview is made of.
@MainActor
private struct Talk {
    let server = FakeServer.connection()
    let listener = ScriptedListener()
    let clock = TestClock()
    let model: AppModel
    let voice: VoiceConversation

    init(level: Float = 0.6, hearsOverSpeech: Bool = false) {
        model = AppModel(server: server, speechEngine: RecordingSpeechEngine())
        listener.level = level
        listener.hearsOverSpeech = hearsOverSpeech
        voice = VoiceConversation(server: server, model: model, listener: listener, clock: clock)
    }

    /// `content` with everything the talk bar reads.
    func showing(_ content: some View, voices: VoiceModelState = .ready) -> some View {
        content
            .environment(server)
            .environment(model)
            .environment(voice)
            .environment(\.speechListener, listener)
            .environment(\.voiceModelStatus, FakeVoices(voices))
            .environment(\.narrator, model.narrator)
    }
}

/// The conversation with `id`, with `talk`'s voice conversation.
@MainActor
private func conversation(_ talk: Talk, _ id: String, voices: VoiceModelState = .ready) -> some View {
    talk.model.select(id)
    return talk.showing(
        NavigationStack {
            MinimalConversationDetail(session: talk.server.session(id)!)
        },
        voices: voices
    )
}

#Preview("Listening, with words coming") {
    let talk = Talk()
    return conversation(talk, SampleCharacters.running.id)
        .task {
            await talk.voice.start(with: SampleCharacters.running.id)
            talk.listener.hear("Could you run the tests")
            talk.listener.guess("and tell me which ones fail")
        }
}

#Preview("Asking who") {
    let talk = Talk()
    return talk.showing(NavigationStack { MinimalSidebar() })
        .task { await talk.voice.start() }
}

#Preview("Held before sending") {
    let talk = Talk()
    return conversation(talk, SampleCharacters.idle.id)
        .task {
            await talk.voice.start(with: SampleCharacters.idle.id)
            talk.listener.hear("Plant roses by the barn.")
            try? await Task.sleep(for: .milliseconds(100))
            talk.clock.advance(by: .seconds(2))
        }
}

#Preview("A request asked") {
    let talk = Talk()
    return conversation(talk, SampleCharacters.waitingForYou.id)
        .task { await talk.voice.start(with: SampleCharacters.waitingForYou.id) }
}

#Preview("Voices not ready") {
    let talk = Talk(level: 0.2)
    return conversation(talk, SampleCharacters.running.id, voices: .downloading(0.4))
        .task { await talk.voice.start(with: SampleCharacters.running.id) }
}

#Preview("The microphone not allowed") {
    let talk = Talk()
    talk.listener.refusal = .notAllowed
    return conversation(talk, SampleCharacters.running.id)
        .task { await talk.voice.start(with: SampleCharacters.running.id) }
}

#Preview("Dark, large text") {
    let talk = Talk(hearsOverSpeech: true)
    return conversation(talk, SampleCharacters.running.id)
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.xxxLarge)
        .task {
            await talk.voice.start(with: SampleCharacters.running.id)
            talk.listener.guess("What are your helpers doing")
        }
}

#Preview("Level meter") {
    let talk = Talk(level: 0.8)
    return talk.showing(TalkLevelMeter().padding())
}

#Preview("Talk buttons") {
    let talk = Talk()
    return talk.showing(
        HStack {
            TalkButton(session: talk.server.session(SampleCharacters.running.id)!)
            HandsFreeTalkButton()
        }
        .padding()
    )
}

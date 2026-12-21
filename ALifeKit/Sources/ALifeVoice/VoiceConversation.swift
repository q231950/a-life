import ALifeClient
import Foundation
import Observation

/// What you're saying, as the listener makes it out so far, observed on its
/// own, so the talk bar can show it as it comes without anything else being
/// drawn again.
@MainActor
@Observable
public final class HeardSoFar {
    /// The words settled so far.
    public private(set) var settled = ""
    /// The words still being guessed at, after the settled ones.
    public private(set) var guess = ""

    init() {}

    /// Everything heard so far, settled and guessed.
    public var text: String {
        [settled, guess].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Whether nothing has been heard since what you said last was over.
    public var isEmpty: Bool {
        settled.isEmpty && guess.isEmpty
    }

    func take(_ heard: Heard) {
        let text = heard.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if heard.isSettled {
            if !text.isEmpty { settled = settled.isEmpty ? text : settled + " " + text }
            if !guess.isEmpty { guess = "" }
        } else if guess != text {
            guess = text
        }
    }

    func clear() {
        if !settled.isEmpty { settled = "" }
        if !guess.isEmpty { guess = "" }
    }
}

/// A conversation with the characters out loud, with nothing on the screen
/// needed: you speak, what you said is sent to the character you're
/// talking to, and its replies are said back in its voice.
///
/// It goes round a loop. It listens; once you've been quiet for a moment
/// (`EndOfUtterance`), what you said is over, and it is a command or a
/// message (`VoiceCommand`). A message is held for a moment, in which
/// "cancel" takes it back, then sent, as a message through Siri, so the
/// server notes it may have been misheard; "over" or "send it" at the end
/// sends it at once. The character's replies are said by the `Narrator`,
/// since the character you're talking to is in earshot (`AppModel`'s
/// `voicePartnerID`), and listening carries on throughout: start to speak
/// over a reply and it stops, if the listener can hear you over it.
///
/// At a pause, when nothing is being said and you aren't speaking, it says
/// what has happened: it asks the character's requests, one at a time,
/// oldest first; says once that it ran into the usage limit; and asks
/// whether to take a call, or to move over to another character waiting
/// for you. It ends when you say goodbye, or after two minutes in which you
/// said nothing and the character wasn't working.
///
/// Its own words go through the `Narrator` too (`announce(_:voice:)`), so
/// it never talks over a character. It relies on the `AppModel` feeding the
/// narrator (`startNarrating()`), as the interface that shows it does. What
/// only the platform can do is handed in: the microphone (`SpeechListening`),
/// the clock (`VoiceClock`) and what it does to the characters
/// (`CharacterActions`), so the tests can hand in their own.
@MainActor
@Observable
public final class VoiceConversation {
    /// A question the conversation asked you, waiting for a yes or no.
    public enum Question: Equatable, Sendable {
        /// One of the character's requests: allow it?
        case approval(sessionID: String, approvalID: String)
        /// Stop this character, dropping whatever it is doing?
        case stop(sessionID: String)
        /// Take this character's call, ringing or missed?
        case call(from: String)
        /// Move over to this character, which is waiting for you?
        case talkTo(sessionID: String)
        /// Turn this character's auto approve on, or off?
        case autoApprove(sessionID: String, on: Bool)
    }

    /// Where the conversation is in its loop.
    public enum Phase: Equatable, Sendable {
        /// Not on.
        case off
        /// Listening for who you'd like to talk to.
        case choosing
        /// Listening to you.
        case listening
        /// What you said is over, and is held a moment before it is sent,
        /// in which "cancel" takes it back.
        case holding(String)
        /// Sending what you said.
        case sending(String)
        /// Waiting for your yes or no.
        case asking(Question)
    }

    /// How long what you said is held before it is sent.
    public static let holdFor: Duration = .seconds(1)
    /// How often, while the character works, there is a quiet tick to say
    /// it's still at it.
    public static let tickEvery: Duration = .seconds(15)
    /// How long without you saying anything, and without the character
    /// working, before the conversation ends by itself.
    public static let endsAfter: Duration = .seconds(120)
    /// How many times a question is asked again when the answer is neither
    /// yes nor no, before it is left on the screen.
    public static let reAsks = 2

    /// Where the conversation is in its loop.
    public private(set) var phase = Phase.off
    /// The character you're talking to, by session id, or `nil` while you
    /// haven't picked one.
    public private(set) var partnerID: String?
    /// What you're saying, as it is heard.
    public let heard = HeardSoFar()
    /// Why the conversation couldn't start, or what last went wrong, for
    /// the talk bar to show.
    public private(set) var problem: String?
    /// What you said that didn't send, kept for "try again".
    public private(set) var unsent: String?
    /// Goes up by one every `tickEvery` while the character you're talking
    /// to works, for a quiet tick to say it's still at it.
    public private(set) var ticks = 0
    /// How long a pause ends what you said.
    public var pause = EndOfUtterance.Pause.normal

    @ObservationIgnored private let server: ServerConnection
    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private let listener: any SpeechListening
    @ObservationIgnored private let clock: any VoiceClock
    @ObservationIgnored private let actions: any CharacterActions
    @ObservationIgnored private let ownVoice: Int?
    @ObservationIgnored private let time: (Date) -> String
    @ObservationIgnored private let date: () -> Date

    /// Counts each start and end, so what an earlier one left waiting to
    /// happen knows it's over.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?
    /// How many things in hand, such as sending or answering, haven't
    /// finished: until they have, it isn't a pause.
    @ObservationIgnored private var handling = 0
    /// Whether it is saying goodbye, and hears nothing more.
    @ObservationIgnored private var isEnding = false
    /// When you were last heard.
    @ObservationIgnored private var lastHeardAt = Duration.zero
    /// Since when you've said nothing and the character hasn't worked.
    @ObservationIgnored private var quietSince = Duration.zero
    /// When what you said, held, is sent.
    @ObservationIgnored private var holdUntil: Duration?
    /// When the next tick is, while the character works.
    @ObservationIgnored private var nextTick: Duration?
    /// Whether the character was working when last looked at.
    @ObservationIgnored private var wasWorking = false
    /// Whether what you're saying now started while something was being
    /// said that the listener couldn't hear you over: only "stop" counts.
    @ObservationIgnored private var startedOverSpeech = false
    /// How many answers to the question being asked were neither yes nor no.
    @ObservationIgnored private var tries = 0
    /// The characters to choose between when one of them was asked for by
    /// a name that fits several, by session id. Empty for everyone.
    @ObservationIgnored private var choices: [String] = []
    /// The requests asked already, by id, so each is asked once.
    @ObservationIgnored private var asked: Set<String> = []
    /// The usage limits said already, by character and when it carries on.
    @ObservationIgnored private var toldLimits: Set<String> = []
    /// The characters whose ringing call was announced already.
    @ObservationIgnored private var announcedCalls: Set<String> = []
    /// The characters announced already as waiting for you.
    @ObservationIgnored private var announcedWaiting: Set<String> = []
    /// What the conversation said last, and in which voice, for "say that
    /// again", with the character's last reply at the time.
    @ObservationIgnored private var lastSaid: (text: String, voice: Int, replyID: String?)?

    /// `server` has the characters, `model` the narrator and who is picked,
    /// `listener` hears you, `clock` tells the time, and `actions` reach the
    /// characters. `ownVoice` is the voice the conversation's own words are
    /// said in; by default, the one after the characters', which none of
    /// them has. `time` says a time of day, as "15:01", and `date` is now.
    public init(
        server: ServerConnection,
        model: AppModel,
        listener: any SpeechListening,
        clock: any VoiceClock = ContinuousVoiceClock(),
        actions: any CharacterActions = SessionActions(),
        ownVoice: Int? = nil,
        time: @escaping (Date) -> String = VoiceReplies.timeOfDay,
        date: @escaping () -> Date = Date.init
    ) {
        self.server = server
        self.model = model
        self.listener = listener
        self.clock = clock
        self.actions = actions
        self.ownVoice = ownVoice
        self.time = time
        self.date = date
    }

    private var narrator: Narrator { model.narrator }

    /// The character you're talking to, if it is still on the server.
    public var partner: AgentSession? {
        partnerID.flatMap { server.session($0) }
    }

    /// Whether anything is being said: a reply, a call, or the
    /// conversation's own words.
    public var isSpeaking: Bool {
        narrator.isSpeaking
    }

    // MARK: Starting and ending

    /// Starts a voice conversation with the character with `id`, or, with
    /// none, one that asks who you'd like to talk to. With one on already,
    /// moves it over to `id` instead, as only one runs at once. Returns
    /// once it is listening, or once `problem` says why it can't, without
    /// waiting for anything to be said.
    public func start(with id: String? = nil) async {
        guard phase == .off else {
            if let id, id != partnerID { handle { await self.move(to: id) } }
            return
        }
        problem = nil
        let stream: AsyncStream<Heard>
        do {
            stream = try await listener.start(names: server.sessions.map(\.name))
        } catch {
            problem = (error as? SpeechListeningError)?.explanation ?? error.localizedDescription
            return
        }
        generation += 1
        let generation = generation
        handling = 0
        isEnding = false
        phase = .choosing
        quietSince = clock.now
        // Only what happens from now on is announced.
        announcedCalls = Set(narrator.incomingCalls.map(\.speakerID))
        announcedWaiting = Set(server.cast.waiting)
        listening = Task { [weak self] in
            for await heard in stream {
                self?.take(heard)
            }
            self?.listenerStopped(generation)
        }
        if let id, let session = server.session(id) {
            if becomePartner(id) {
                handle { await self.askAboutMissedCall(from: session, greeting: false) }
            }
        } else {
            handle { await self.say("Who would you like to talk to?") }
        }
        follow(generation)
    }

    /// Ends the voice conversation at once: it stops listening, and stops
    /// its own words. What the characters say is no longer said.
    public func end() {
        guard phase != .off else { return }
        generation += 1
        phase = .off
        listening?.cancel()
        listening = nil
        timer?.cancel()
        timer = nil
        listener.stop()
        heard.clear()
        partnerID = nil
        model.voicePartnerID = nil
        holdUntil = nil
        nextTick = nil
        choices = []
        narrator.stopAnnouncements()
    }

    /// Says goodbye, then ends.
    private func finish(saying words: String = "Talk to you later.") async {
        let generation = generation
        isEnding = true
        listener.stop()
        await say(words)
        guard generation == self.generation else { return }
        end()
    }

    /// The listener stopped by itself, as when something else took the
    /// microphone for good: the conversation is over.
    private func listenerStopped(_ generation: Int) {
        guard generation == self.generation, !isEnding else { return }
        end()
    }

    // MARK: Buttons

    /// Stops whatever is being said to you, without sending anything: the
    /// rest of the character's reply counts as heard, and is still in the
    /// conversation.
    public func stopSpeaking() {
        if let partnerID { narrator.cutOff(partnerID) }
        narrator.stopAnnouncements()
    }

    /// Puts away what went wrong, once you've read it.
    public func dismissProblem() {
        if problem != nil { problem = nil }
    }

    /// Takes back what you said, in the moment it is held before it is
    /// sent, and listens again.
    public func cancelHeld() {
        guard case .holding = phase else { return }
        holdUntil = nil
        phase = .listening
        reschedule()
    }

    // MARK: Hearing you

    /// Takes in what the listener heard.
    private func take(_ heard: Heard) {
        guard phase != .off, !isEnding else { return }
        if self.heard.isEmpty {
            // You started to speak.
            startedOverSpeech = narrator.isSpeaking && !listener.hearsOverSpeech
            if narrator.isSpeaking, listener.hearsOverSpeech { stopSpeaking() }
        }
        self.heard.take(heard)
        let now = clock.now
        lastHeardAt = now
        quietSince = now
        if heard.isSettled, self.heard.guess.isEmpty, VoiceCommand.ending(self.heard.settled).sendsNow {
            utteranceEnded()
        } else {
            reschedule()
        }
    }

    /// What you said is over: it is acted on, unless it started over a
    /// voice the listener couldn't hear you over, when only "stop" counts.
    private func utteranceEnded() {
        let text = heard.text
        let overSpeech = startedOverSpeech
        heard.clear()
        startedOverSpeech = false
        reschedule()
        guard !text.isEmpty else { return }
        if overSpeech {
            if VoiceCommand.reading(text, names: names) == .stopSpeaking { stopSpeaking() }
            return
        }
        if case .holding(let held) = phase {
            // Settled at once, so the moment running out can't send it first.
            heardWhileHolding(held, text)
            return
        }
        handle { await self.respond(to: text) }
    }

    /// You said `text` while `held` was held before sending: "cancel" takes
    /// it back, and anything else is more of the same message, which waits
    /// a moment more, unless it ends in "over" or "send it".
    private func heardWhileHolding(_ held: String, _ text: String) {
        holdUntil = nil
        if VoiceCommand.takesBack(text) {
            cancelHeld()
            return
        }
        let (more, sendsNow) = VoiceCommand.ending(text)
        let words = more.isEmpty ? held : held + " " + more
        if sendsNow {
            handle { await self.send(words) }
        } else {
            hold(words)
        }
    }

    /// Does what `text` asks, as where the loop is.
    private func respond(to text: String) async {
        switch phase {
        case .off:
            return
        case .holding(let held):
            heardWhileHolding(held, text)
        case .asking(let question):
            await answer(question, with: text)
        case .choosing:
            await choose(text)
        case .listening, .sending:
            await act(on: VoiceCommand.reading(text, names: names), said: text)
        }
    }

    /// The characters' names, for commands that name one.
    private var names: [String] {
        server.sessions.map(\.name)
    }

    private func act(on command: VoiceCommand, said: String) async {
        guard let partner else {
            await choose(said)
            return
        }
        switch command {
        case .message(let text):
            let (words, sendsNow) = VoiceCommand.ending(text)
            if words.isEmpty {
                if let unsent { await send(unsent) }
            } else if sendsNow {
                await send(words)
            } else {
                hold(words)
            }
        case .stopSpeaking:
            stopSpeaking()
        case .stopWorking(let name):
            let named: AgentSession?
            if let name { named = found(by: name) } else { named = partner }
            guard let session = named else {
                await say("I don't know anyone called that.")
                return
            }
            await ask(.stop(sessionID: session.id), "Stop \(session.name)? It will drop whatever it is doing.")
        case .sayAgain:
            await sayAgain()
        case .readItAll:
            await readItAll()
        case .talkTo(let name):
            await talk(toNamed: name)
        case .whoIsWorking:
            await say(VoiceReplies.whoIsWorking(in: server, time: time))
        case .whoIsWaiting:
            await whoIsWaiting()
        case .whatAreYouDoing:
            await say(VoiceReplies.whatIsItDoing(partner, time: time), voice: voice(of: partner.id))
        case .whatAreYourHelpersDoing:
            await say(VoiceReplies.helpers(partner.helpers, at: date()), voice: voice(of: partner.id))
        case .whatDidIMiss:
            await whatDidIMiss()
        case .approveEverything, .askMeFirst:
            let on = command == .approveEverything
            if partner.autoApprove == on {
                await say(on ? "\(partner.name)'s requests are approved already." : "\(partner.name) asks you first already.")
            } else {
                let question = on
                    ? "Approve everything \(partner.name) asks from now on, without asking you?"
                    : "Have \(partner.name) ask you first from now on?"
                await ask(.autoApprove(sessionID: partner.id, on: on), question)
            }
        case .hangUp:
            if let caller = narrator.callInProgress {
                narrator.endCall(with: caller)
            } else {
                await say("There's no call to hang up.")
            }
        case .tryAgain:
            if let unsent {
                await send(unsent)
            } else {
                await say("There's nothing to send again.")
            }
        case .goodbye:
            await finish()
        }
    }

    // MARK: Sending

    /// Holds `words` a moment, in which "cancel" takes them back, then
    /// sends them.
    private func hold(_ words: String) {
        phase = .holding(words)
        holdUntil = clock.now + Self.holdFor
        reschedule()
    }

    private func send(_ words: String) async {
        guard let partner else { return }
        holdUntil = nil
        phase = .sending(words)
        let sent = await actions.send(words, to: partner)
        guard phase == .sending(words) else { return }
        phase = .listening
        reschedule()
        if sent {
            unsent = nil
            narrator.hangUp(on: partner.id)
        } else {
            unsent = words
            let reason = partner.lastError.map(Self.asClause) ?? "something went wrong."
            problem = "That didn't send: \(reason)"
            await say("That didn't send: \(reason)")
        }
    }

    /// `text` to go after a colon: with a small first letter, unless it is a
    /// name or an abbreviation, and a full stop at the end.
    private static func asClause(_ text: String) -> String {
        var clause = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = clause.first, first.isUppercase, clause.dropFirst().first?.isLowercase == true {
            clause = first.lowercased() + clause.dropFirst()
        }
        if let last = clause.last, !".!?".contains(last) { clause += "." }
        return clause
    }

    // MARK: Asking

    /// Asks `question`, saying `text` in `voice`, and waits for a yes or no.
    private func ask(_ question: Question, _ text: String, voice: Int? = nil) async {
        phase = .asking(question)
        tries = 0
        await say(text, voice: voice)
    }

    private func answer(_ question: Question, with text: String) async {
        if let answer = VoiceCommand.answer(text) {
            phase = resting
            await settle(question, answer)
            return
        }
        let command = VoiceCommand.reading(text, names: names)
        switch command {
        case .message:
            break
        case .stopSpeaking:
            // Still asking, only quieter.
            stopSpeaking()
            return
        case .sayAgain:
            await sayAgain()
            return
        case .readItAll:
            await readItAll()
            return
        default:
            // Another command leaves the question unanswered, and is done.
            phase = resting
            await act(on: command, said: text)
            return
        }
        tries += 1
        if tries <= Self.reAsks {
            await say("Sorry, yes or no?")
        } else {
            phase = resting
            if case .approval = question {
                await say("I'll leave it waiting on the screen.")
            } else {
                await say("I'll leave it.")
            }
        }
    }

    /// Does what you answered to `question`.
    private func settle(_ question: Question, _ answer: VoiceCommand.Answer) async {
        let yes = answer == .yes
        switch question {
        case .approval(let sessionID, let approvalID):
            guard let session = server.session(sessionID),
                  let approval = session.pendingApprovals.first(where: { $0.id == approvalID })
            else {
                await say("That was answered already.")
                return
            }
            await actions.respond(to: approval, allow: yes, in: session)
            await say(yes ? "Allowed." : "Denied.")
        case .stop(let sessionID):
            guard let session = server.session(sessionID) else { return }
            guard yes else {
                await say("All right, \(session.name) carries on.")
                return
            }
            await actions.interrupt(session)
            await say("Stopped \(session.name).")
        case .call(let from):
            if yes {
                narrator.take(callFrom: from)
            } else {
                model.decline(callFrom: from)
            }
            // Asked on moving over to it: now it is picked.
            if from == partnerID { model.select(from) }
        case .talkTo(let sessionID):
            if yes {
                await move(to: sessionID)
            } else {
                await say("All right.")
            }
        case .autoApprove(let sessionID, let on):
            guard let session = server.session(sessionID) else { return }
            guard yes else {
                await say("All right, nothing's changed.")
                return
            }
            await actions.setAutoApprove(on, for: session)
            await say(on ? "\(session.name)'s requests are approved from now on." : "\(session.name) asks you first from now on.")
        }
    }

    /// Where the loop rests between things: listening to you, or for who
    /// you'd like to talk to while you haven't picked anyone.
    private var resting: Phase {
        partnerID == nil ? .choosing : .listening
    }

    // MARK: Who to talk to

    /// Takes what you said, while it listens for who you'd like to talk
    /// to, as a name, unless it is one of the commands that don't need
    /// anyone.
    private func choose(_ text: String) async {
        switch VoiceCommand.reading(text, names: names) {
        case .goodbye: await finish()
        case .stopSpeaking: stopSpeaking()
        case .sayAgain: await sayAgain()
        case .whoIsWaiting: await whoIsWaiting()
        case .whoIsWorking: await say(VoiceReplies.whoIsWorking(in: server, time: time))
        case .whatDidIMiss: await whatDidIMiss()
        case .talkTo(let name): await talk(toNamed: name)
        default: await talk(toNamed: text)
        }
    }

    /// Moves over to the character `name` means: straight there for one
    /// clear match, asking between close ones, and saying who's here for
    /// none.
    private func talk(toNamed name: String) async {
        let everyone = server.sessions.map { AgentMatcher.Candidate(id: $0.id, name: $0.name) }
        let offered = everyone.filter { choices.contains($0.id) }
        var found = offered.isEmpty ? [] : AgentMatcher.closest(name, among: offered)
        if found.isEmpty { found = AgentMatcher.closest(name, among: everyone) }
        switch found.count {
        case 0:
            await say("I don't know anyone called that. Who's here: \(VoiceReplies.list(everyone.map(\.name), joinedBy: "and")).")
        case 1 where found[0].id == partnerID:
            await say("You're talking to \(found[0].name) already.")
        case 1:
            await move(to: found[0].id)
        default:
            choices = found.map(\.id)
            phase = .choosing
            await say(VoiceReplies.list(found.map(\.name), joinedBy: "or") + "?")
        }
    }

    /// The character `name` means, if it is clear.
    private func found(by name: String) -> AgentSession? {
        let everyone = server.sessions.map { AgentMatcher.Candidate(id: $0.id, name: $0.name) }
        let found = AgentMatcher.closest(name, among: everyone)
        return found.count == 1 ? server.session(found[0].id) : nil
    }

    /// Moves the conversation over to the character with `id`, and picks it
    /// in the list too, so the screen follows. What the one before was
    /// saying is cut off, and kept for a call. If the new one left you a
    /// missed call, you're asked whether to hear it first.
    private func move(to id: String, greeting: Bool = true) async {
        guard let session = server.session(id) else { return }
        if becomePartner(id) {
            await askAboutMissedCall(from: session, greeting: greeting)
        } else if greeting {
            await say("Here's \(session.name).")
        }
    }

    /// Makes the character with `id` the one you're talking to, and picks
    /// it, unless it left you a missed call: then it is picked once you've
    /// said whether to hear it, since picking it clears it. Returns whether
    /// it did.
    private func becomePartner(_ id: String) -> Bool {
        choices = []
        partnerID = id
        model.voicePartnerID = id
        wasWorking = false
        nextTick = nil
        if narrator.hasMissedCall(id) {
            phase = .asking(.call(from: id))
            return true
        }
        model.select(id)
        phase = .listening
        reschedule()
        return false
    }

    private func askAboutMissedCall(from session: AgentSession, greeting: Bool) async {
        let lead = greeting ? "Here's \(session.name). " : ""
        await ask(.call(from: session.id), "\(lead)You have a missed call from \(session.name). Hear it?")
    }

    // MARK: Answering from what's known

    private func whoIsWaiting() async {
        let waiting = server.cast.waiting
        let text = VoiceReplies.whoIsWaiting(in: server)
        switch waiting.count {
        case 0:
            await say(text)
        case 1:
            await ask(.talkTo(sessionID: waiting[0]), text)
        default:
            choices = waiting
            phase = .choosing
            await say(text)
        }
    }

    /// Takes every call and missed call, in turn.
    private func whatDidIMiss() async {
        let callers = narrator.calls.map(\.speakerID)
        guard !callers.isEmpty else {
            await say("Nothing. You're all caught up.")
            return
        }
        let names = callers.map { server.session($0)?.name ?? $0 }
        await say(callers.count == 1 ? "One call, from \(names[0])." : "\(callers.count) calls: from \(VoiceReplies.list(names, joinedBy: "and")).")
        for caller in callers {
            narrator.take(callFrom: caller)
        }
    }

    /// Says again the character's last reply, if it came after what the
    /// conversation last said, or else what the conversation last said; a
    /// question is asked again.
    private func sayAgain() async {
        let reply = partner.flatMap { $0.transcript.last(where: { $0.kind == .agent }) }
        if let lastSaid, reply?.id == lastSaid.replyID {
            await narrator.announce(lastSaid.text, voice: lastSaid.voice)
        } else if let partner, let reply, case let text = SpokenText.reply(reply.text), !text.isEmpty {
            await say(text, voice: voice(of: partner.id))
        } else {
            await say("There's nothing to say again.")
        }
    }

    /// Says the whole of the request being asked, or the oldest one, and
    /// asks it again.
    private func readItAll() async {
        guard let partner, !partner.pendingApprovals.isEmpty else {
            await say("There's nothing waiting to be read.")
            return
        }
        var approval = partner.pendingApprovals[0]
        if case .asking(.approval(_, let approvalID)) = phase,
           let asked = partner.pendingApprovals.first(where: { $0.id == approvalID }) {
            approval = asked
        }
        let voice = voice(of: partner.id)
        let whole = SpokenText.from(approval.input)
        await say(whole.isEmpty ? SpokenText.request(approval) : whole, voice: voice)
        if case .asking(.approval) = phase { await say("Shall I?", voice: voice) }
    }

    // MARK: Speaking

    /// Says `text`, in `voice`, or the conversation's own.
    private func say(_ text: String, voice: Int? = nil) async {
        let voice = voice ?? ownVoice ?? server.sessions.count
        lastSaid = (text, voice, partner?.transcript.last(where: { $0.kind == .agent })?.id)
        await narrator.announce(text, voice: voice)
    }

    /// The voice the character with `id` speaks in: its place on the
    /// server, as the narrator gives it.
    private func voice(of id: String) -> Int {
        server.sessions.firstIndex { $0.id == id } ?? 0
    }

    // MARK: At a pause

    /// Whether nothing is going on: you aren't speaking, nothing is being
    /// said, nothing is in hand, and it is listening to you.
    private var isAtAPause: Bool {
        phase == .listening && heard.isEmpty && !narrator.isSpeaking && handling == 0 && !isEnding
    }

    /// Whether the character you're talking to is working: not paused by
    /// the usage limit, nor waiting for you.
    private var isPartnerWorking: Bool {
        partner?.status == .running
    }

    /// Follows what the conversation reads, checking each time any of it
    /// changes, for as long as `generation` is the one going.
    private func follow(_ generation: Int) {
        guard generation == self.generation, phase != .off else { return }
        withObservationTracking {
            watch()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.follow(generation) }
        }
        check()
    }

    /// Reads everything a check depends on.
    private func watch() {
        _ = phase
        _ = heard.text
        _ = narrator.isSpeaking
        _ = narrator.calls
        _ = server.cast.waiting
        if let partner {
            _ = partner.status
            _ = partner.pendingApprovals
            _ = partner.isWaitingForYou
            _ = partner.isPausedByUsageLimit
            _ = partner.resumesAt
        }
    }

    /// Catches up with what changed, and, at a pause, says the next thing
    /// that happened.
    private func check() {
        guard phase != .off else { return }
        let working = isPartnerWorking
        if working || wasWorking { quietSince = clock.now }
        wasWorking = working
        announcedCalls.formIntersection(narrator.incomingCalls.map(\.speakerID))
        announcedWaiting.formIntersection(server.cast.waiting)
        // A request answered elsewhere isn't asked any more.
        if case .asking(.approval(let sessionID, let approvalID)) = phase,
           server.session(sessionID)?.pendingApprovals.contains(where: { $0.id == approvalID }) != true {
            phase = resting
        }
        reschedule()
        guard isAtAPause, let next = nextThing() else { return }
        handle(next)
    }

    /// The next thing to say at a pause, if anything happened: the
    /// character's oldest request not asked yet, that it ran into the usage
    /// limit, a call, or another character waiting for you.
    private func nextThing() -> (() async -> Void)? {
        if let partner {
            let voice = voice(of: partner.id)
            if partner.isWaitingForYou, let approval = partner.pendingApprovals.first(where: { !asked.contains($0.id) }) {
                asked.insert(approval.id)
                return { await self.ask(.approval(sessionID: partner.id, approvalID: approval.id), SpokenText.request(approval), voice: voice) }
            }
            if partner.isPausedByUsageLimit {
                let key = "\(partner.id)@\(partner.resumesAt?.timeIntervalSince1970 ?? 0)"
                if !toldLimits.contains(key) {
                    toldLimits.insert(key)
                    let carriesOn = partner.resumesAt.map { "carries on at \(time($0))" } ?? "carries on once it resets"
                    return { await self.say("\(partner.name) has run into the usage limit and \(carriesOn).") }
                }
            }
        }
        if let call = narrator.incomingCalls.first(where: { $0.speakerID != partnerID && !announcedCalls.contains($0.speakerID) }) {
            announcedCalls.insert(call.speakerID)
            let name = server.session(call.speakerID)?.name ?? call.speakerID
            return { await self.ask(.call(from: call.speakerID), "\(name) has finished and has something to tell you. Take it?") }
        }
        if let waiting = server.cast.waiting.first(where: { $0 != partnerID && !announcedWaiting.contains($0) }) {
            announcedWaiting.insert(waiting)
            let name = server.session(waiting)?.name ?? waiting
            return { await self.ask(.talkTo(sessionID: waiting), "\(name) is waiting for you. Talk to it?") }
        }
        return nil
    }

    /// Does `work`, which isn't a pause until it is done, then checks
    /// what happened meanwhile.
    private func handle(_ work: @escaping () async -> Void) {
        let generation = generation
        handling += 1
        Task {
            await work()
            // One started before the conversation was ended isn't counted.
            guard generation == self.generation else { return }
            handling -= 1
            check()
        }
    }

    // MARK: Time

    /// Waits for the next time something is due: the end of what you're
    /// saying, sending what is held, the next tick, or the end of the
    /// conversation.
    private func reschedule() {
        timer?.cancel()
        timer = nil
        guard phase != .off else { return }
        let now = clock.now
        var deadlines = [quietSince + Self.endsAfter]
        if let end = EndOfUtterance.deadline(settled: heard.settled, guess: heard.guess, lastHeardAt: lastHeardAt, pause: pause) {
            deadlines.append(end)
        }
        if case .holding = phase, let holdUntil { deadlines.append(holdUntil) }
        if isPartnerWorking {
            if nextTick == nil { nextTick = now + Self.tickEvery }
            deadlines.append(nextTick!)
        } else {
            nextTick = nil
        }
        guard let deadline = deadlines.min() else { return }
        let clock = clock
        let generation = generation
        timer = Task { [weak self] in
            do {
                try await clock.sleep(until: deadline)
            } catch {
                return
            }
            self?.timeArrived(generation)
        }
    }

    private func timeArrived(_ generation: Int) {
        guard generation == self.generation, phase != .off else { return }
        timer = nil
        let now = clock.now
        if !heard.isEmpty, EndOfUtterance.isOver(settled: heard.settled, guess: heard.guess, lastHeardAt: lastHeardAt, pause: pause, at: now) {
            utteranceEnded()
        }
        if case .holding(let words) = phase, heard.isEmpty, let holdUntil, now >= holdUntil {
            self.holdUntil = nil
            handle { await self.send(words) }
        }
        if let nextTick, now >= nextTick {
            ticks += 1
            self.nextTick = now + Self.tickEvery
        }
        if now >= quietSince + Self.endsAfter {
            let isQuiet = heard.isEmpty && !narrator.isSpeaking && handling == 0 && !isPartnerWorking
            let isWaitingForYou: Bool
            switch phase {
            case .listening, .choosing, .asking: isWaitingForYou = true
            case .off, .holding, .sending: isWaitingForYou = false
            }
            if isQuiet, isWaitingForYou {
                handle { await self.finish() }
                return
            }
            quietSince = now
        }
        reschedule()
    }
}

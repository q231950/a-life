import Foundation
import Observation

/// Something that can say a character's lines out loud. The app's speaks
/// with Phonon; the tests use one that only writes down what it was asked.
@MainActor
public protocol SpeechEngine: AnyObject {
    /// Says `text` in the `voice`th of the engine's voices (whichever it
    /// likes, as long as each number always gets the same one), and returns
    /// once it has been said, or stopped.
    func say(_ text: String, voice: Int) async
    /// Stops whatever is being said, at once.
    func stop()
}

/// Whether one character is calling you, kept by the `Narrator` for each
/// character, so a view showing one character's call is drawn again when
/// that character's call changes, not when anyone else's does.
@MainActor
@Observable
public final class CallState {
    /// Whether the character is calling you now. A missed call doesn't ring.
    public internal(set) var isCalling = false
    /// Whether the character left you a missed call.
    public internal(set) var hasMissedCall = false

    init() {}
}

/// How close you have to stand to a character to hear what it says.
public enum Earshot {
    /// Across the grass, in tiles, whatever the height.
    public static let distance: Float = 3

    /// Whether a character standing at `speaker` can be heard by you at
    /// `listener`. Each is a spot on the lot: x across, z down.
    public static func contains(listener: (x: Float, z: Float), speaker: (x: Float, z: Float)) -> Bool {
        let dx = speaker.x - listener.x
        let dz = speaker.z - listener.z
        return (dx * dx + dz * dz).squareRoot() <= distance
    }
}

/// Says the characters' lines out loud, in a voice each, while you stand
/// close enough to hear them, and rings you about the rest.
///
/// Only what a character says to you is spoken, not your own messages, its
/// tool calls or its errors. Lines are said one at a time, in the order they
/// came; walking away from a character cuts it off. What a character says
/// while you are out of earshot, or hadn't heard yet when you walked off, is
/// kept for it, and once its job is done it calls you with it: take the call
/// to hear the lot in its voice, wherever you are, decline it, or hang up,
/// before you take it or while it talks.
/// Each call is written down in the log too, so declining or hanging up
/// loses nothing. A character whose conversation is open in front of you
/// is in sight: what it says there is read, so it is never kept for a call,
/// whether or not it is also said.
///
/// What happened while you were away is never said and never rings: an
/// `AgentSession`'s `newMessages` leave out what was replayed on connecting,
/// and what a character said while finishing a job it had before you came.
/// A character that finished a job while you were away leaves you a missed
/// call instead, without a sound: call it back to hear what it had to say.
/// Which replies you have heard, or let go, is kept between launches, so a
/// job you heard out isn't a missed call the next time.
@MainActor
@Observable
public final class Narrator {
    /// One character, as the narrator hears it.
    public struct Speaker: Equatable {
        public let id: String
        /// Its name, for the log. Its id if it has none.
        public let name: String
        /// What was said in its session lately, oldest first.
        public let messages: [Message]
        /// Whether it is still on the job. Once it isn't, whatever you
        /// missed of what it said turns into a call.
        public let isWorking: Bool
        /// What it said in the job it finished while you were away, oldest
        /// first, for a missed call. Empty if it didn't finish one.
        public let finishedWhileAway: [Message]

        public init(
            id: String,
            name: String? = nil,
            messages: [Message],
            isWorking: Bool = false,
            finishedWhileAway: [Message] = []
        ) {
            self.id = id
            self.name = name ?? id
            self.messages = messages
            self.isWorking = isWorking
            self.finishedWhileAway = finishedWhileAway
        }
    }

    /// A character calling you, because it finished a job while you were too
    /// far away to hear what it had to say, or a missed call, because it
    /// finished one while you were away.
    public struct Call: Equatable, Identifiable {
        /// The character calling, by session.
        public let speakerID: String
        /// What you missed, oldest first, as it will be said.
        public internal(set) var lines: [String]
        /// Whether it is a missed call, left while you were away, rather
        /// than one ringing now. It waits for you to call back.
        public internal(set) var isMissed = false
        let voice: Int
        /// The last of the character's messages in the call, to remember it
        /// as heard once you take it or let it go.
        var lastMessageID: String

        public var id: String { speakerID }
    }

    /// A line waiting to be said, or being said.
    struct Line: Equatable {
        let speakerID: String
        let voice: Int
        let text: String
        /// The message it comes from.
        let messageID: String
        /// Part of a call you took, so said wherever you stand.
        var isCall = false
        /// Part of a call you hung up on, still stopping.
        var isHungUp = false
        /// Set for words of the voice conversation's own (`announce(_:voice:)`)
        /// rather than a character's line, to tell whoever is waiting for
        /// them once they're said. Nobody's, so earshot doesn't touch them.
        var announcementID: Int?

        /// A character's own line, as opposed to a call it makes or words
        /// of the voice conversation's.
        var isPlainLine: Bool { !isCall && announcementID == nil }
    }

    @ObservationIgnored private let engine: any SpeechEngine
    /// Where each call is written down.
    @ObservationIgnored private weak var log: EventLog?
    /// Each speaker's name, for the log.
    @ObservationIgnored private var names: [String: String] = [:]
    /// The messages already heard (spoken, kept or let go), by speaker.
    @ObservationIgnored private var heard: [String: Set<String>] = [:]
    /// Who was still on the job when last heard from.
    @ObservationIgnored private var working: Set<String> = []
    /// Where the replies you have heard are kept between launches.
    @ObservationIgnored private let heardStore: any HeardRepliesStoring
    /// The last reply you heard from each speaker, or let go unheard.
    @ObservationIgnored private var lastHeard: [String: String]
    /// The last replies of jobs finished while you were away that have been
    /// a missed call already, so each is one only once.
    @ObservationIgnored private var offered: Set<String> = []
    /// Each character's call, for `callState(for:)`, made when first asked for.
    @ObservationIgnored private var callStates: [String: CallState] = [:]
    /// Whoever is waiting for each of the announcements not said yet, by id.
    @ObservationIgnored private var announcements: [Int: CheckedContinuation<Void, Never>] = [:]
    /// The id the next announcement gets.
    @ObservationIgnored private var nextAnnouncement = 0
    /// The lines you missed from characters still on the job, by speaker.
    private(set) var missed: [String: [Line]] = [:]
    /// The characters calling you, in the order they rang, one call each.
    public private(set) var calls: [Call] = []
    private(set) var waiting: [Line] = []
    private(set) var speaking: Line?

    /// `heardStore` keeps which replies you have heard between launches.
    /// It is in memory unless you say otherwise; the app keeps them in
    /// `UserDefaults`.
    public init(engine: any SpeechEngine, log: EventLog? = nil, heardStore: any HeardRepliesStoring = InMemoryHeardRepliesStore()) {
        self.engine = engine
        self.log = log
        self.heardStore = heardStore
        lastHeard = heardStore.load()
    }

    /// Takes in what the characters have said lately. Each character's voice
    /// is its place in `speakers`. Its new lines are said if it is in
    /// `inEarshot`, and kept for a call if not, unless it is in `inSight`:
    /// its conversation is open in front of you, so what it says there is
    /// read, and it doesn't call you about it.
    public func listen(to speakers: [Speaker], inEarshot: Set<String>, inSight: Set<String> = []) {
        for (voice, speaker) in speakers.enumerated() {
            names[speaker.id] = speaker.name
            var heard = heard[speaker.id] ?? []
            for message in speaker.messages where !heard.contains(message.id) {
                heard.insert(message.id)
                guard message.kind == .agent else { continue }
                // A reply that is mostly code says so, in earshot; one with
                // nothing but code to say isn't worth a call.
                let text = SpokenText.reply(message.text)
                guard !text.isEmpty else { continue }
                let line = Line(speakerID: speaker.id, voice: voice, text: text, messageID: message.id)
                if inEarshot.contains(speaker.id) {
                    waiting.append(line)
                } else if !SpokenText.from(message.text).isEmpty {
                    keep(line, inSight: inSight)
                }
            }
            // Only the ones still listed can come round again.
            self.heard[speaker.id] = heard.intersection(speaker.messages.map(\.id))
            leaveMissedCall(from: speaker, voice: voice, inSight: inSight)
        }
        working = Set(speakers.filter(\.isWorking).map(\.id))
        read(inSight)
        ring()
        callsChanged()
        sayNext()
    }

    /// You or the characters moved: lines from those now out of earshot are
    /// kept for a call, and one being said is cut off and kept too. A call
    /// you took carries on wherever you go. Those in `inSight` have their
    /// conversation open in front of you: what was kept for them is read
    /// there, so it is let go rather than kept for a call, and so is what
    /// they were saying when they went out of earshot.
    public func listenerMoved(inEarshot: Set<String>, inSight: Set<String> = []) {
        let outOfEarshot = waiting.filter { $0.isPlainLine && !inEarshot.contains($0.speakerID) }
        let cutsOff = speaking.map { $0.isPlainLine && !inEarshot.contains($0.speakerID) } == true
        let isRead = inSight.contains { missed[$0]?.isEmpty == false }
        guard !outOfEarshot.isEmpty || cutsOff || isRead else { return }
        waiting.removeAll { $0.isPlainLine && !inEarshot.contains($0.speakerID) }
        var kept = outOfEarshot
        if cutsOff, let speaking {
            kept.insert(speaking, at: 0)
            engine.stop()
        }
        for line in kept {
            keep(line, inSight: inSight)
        }
        read(inSight)
        ring()
        callsChanged()
    }

    /// Keeps `line`, from a character out of earshot, for a call, or lets
    /// it go as read if the character is in `inSight`.
    private func keep(_ line: Line, inSight: Set<String>) {
        if inSight.contains(line.speakerID) {
            markHeard(line.messageID, from: line.speakerID)
        } else {
            missed[line.speakerID, default: []].append(line)
        }
    }

    /// Lets go of the lines kept for a call from each of `inSight`, as
    /// read: their conversations are open in front of you. A call already
    /// made stays.
    private func read(_ inSight: Set<String>) {
        for speakerID in inSight {
            guard let last = missed[speakerID]?.last else { continue }
            markHeard(last.messageID, from: speakerID)
            missed[speakerID] = nil
        }
    }

    /// Answers `speakerID`'s call: what you missed is said next, in its
    /// voice, wherever you stand.
    public func take(callFrom speakerID: String) {
        guard let index = calls.firstIndex(where: { $0.speakerID == speakerID }) else { return }
        let call = calls.remove(at: index)
        markHeard(call.lastMessageID, from: speakerID)
        let lines = call.lines.map { Line(speakerID: speakerID, voice: call.voice, text: $0, messageID: call.lastMessageID, isCall: true) }
        // Ahead of anything else waiting, after any other call you took.
        let place = waiting.lastIndex(where: \.isCall).map { $0 + 1 } ?? 0
        waiting.insert(contentsOf: lines, at: place)
        callsChanged()
        sayNext()
    }

    /// Hangs up on `speakerID` without hearing it out: its call, and
    /// anything kept for one, are let go, and a call you took stops.
    public func hangUp(on speakerID: String) {
        if let call = calls.first(where: { $0.speakerID == speakerID }) {
            markHeard(call.lastMessageID, from: speakerID)
        }
        if let line = missed[speakerID]?.last {
            markHeard(line.messageID, from: speakerID)
        }
        calls.removeAll { $0.speakerID == speakerID }
        missed[speakerID] = nil
        callsChanged()
        endCall(with: speakerID)
    }

    /// The character whose call you took and are hearing now, or will hear
    /// once the line being said is done. `nil` while you're on no call.
    public var callInProgress: String? {
        if let speaking, speaking.isCall, !speaking.isHungUp {
            return speaking.speakerID
        }
        return waiting.first(where: \.isCall)?.speakerID
    }

    /// Ends the call you took with `speakerID`, mid-sentence: the rest of
    /// what it had to say is let go, as heard, and the character is free to
    /// go back to what it was doing. Unlike `hangUp(on:)`, a call it has
    /// made since, ringing now, stays, and what you miss of a job it is on
    /// now is kept, and calls you once that job is done.
    public func endCall(with speakerID: String) {
        waiting.removeAll { $0.isCall && $0.speakerID == speakerID }
        if let line = speaking, line.isCall, !line.isHungUp, line.speakerID == speakerID {
            speaking?.isHungUp = true
            engine.stop()
        }
    }

    /// Declines `speakerID`'s call, ringing or missed, without hearing it or
    /// opening its conversation: what it said in that call counts as dealt
    /// with, so it isn't a missed call later, nor on the next launch. Unlike
    /// hanging up, what you miss of a job it has started since is kept, and
    /// calls you once that job is done.
    public func decline(callFrom speakerID: String) {
        guard let index = calls.firstIndex(where: { $0.speakerID == speakerID }) else { return }
        let call = calls.remove(at: index)
        markHeard(call.lastMessageID, from: speakerID)
        callsChanged()
    }

    /// Whether `speakerID` still has something for you: a call, lines kept
    /// for one, or lines waiting to be said or being said. Until it hasn't,
    /// it stays at its desk.
    public func hasSomethingToSay(_ speakerID: String) -> Bool {
        calls.contains { $0.speakerID == speakerID }
            || missed[speakerID]?.isEmpty == false
            || waiting.contains { $0.speakerID == speakerID }
            || speaking.map { $0.speakerID == speakerID && !$0.isHungUp } == true
    }

    /// Clears `speakerID`'s missed call without calling back, as when you
    /// open its conversation to read what it said. A call ringing now stays.
    public func clearMissedCall(from speakerID: String) {
        guard let index = calls.firstIndex(where: { $0.speakerID == speakerID && $0.isMissed }) else { return }
        let call = calls.remove(at: index)
        markHeard(call.lastMessageID, from: speakerID)
        callsChanged()
    }

    /// Whether `speakerID` is calling you now. A missed call doesn't ring.
    public func isCalling(_ speakerID: String) -> Bool {
        calls.contains { $0.speakerID == speakerID && !$0.isMissed }
    }

    /// Whether `speakerID` left you a missed call.
    public func hasMissedCall(_ speakerID: String) -> Bool {
        calls.contains { $0.speakerID == speakerID && $0.isMissed }
    }

    /// `speakerID`'s call, ringing or missed, observed on its own: a view
    /// that reads it is only drawn again when that character's call changes.
    public func callState(for speakerID: String) -> CallState {
        // Every character with a call has one already, so a new one has no
        // call; `calls` isn't read, so the view asking doesn't follow it.
        if let state = callStates[speakerID] { return state }
        let state = CallState()
        callStates[speakerID] = state
        return state
    }

    /// Brings each character's `CallState` up to date with `calls`, setting
    /// only what changed, and makes one for each character calling.
    private func callsChanged() {
        for call in calls where callStates[call.speakerID] == nil {
            callStates[call.speakerID] = CallState()
        }
        for (speakerID, state) in callStates {
            let isCalling = calls.contains { $0.speakerID == speakerID && !$0.isMissed }
            let hasMissedCall = calls.contains { $0.speakerID == speakerID && $0.isMissed }
            if state.isCalling != isCalling { state.isCalling = isCalling }
            if state.hasMissedCall != hasMissedCall { state.hasMissedCall = hasMissedCall }
        }
    }

    /// The calls ringing now, in the order they rang.
    public var incomingCalls: [Call] {
        calls.filter { !$0.isMissed }
    }

    /// The missed calls, in the order they were left.
    public var missedCalls: [Call] {
        calls.filter(\.isMissed)
    }

    /// Stops talking and forgets what was waiting to be said.
    public func hush() {
        let dropped = waiting
        waiting = []
        for line in dropped { finishAnnouncement(line) }
        if speaking != nil { engine.stop() }
    }

    /// You started to speak over `speakerID`, or told it to be quiet: the
    /// line it is saying stops, and the rest of what it was waiting to say
    /// is let go, as heard. It is all still in its conversation. Its calls,
    /// ringing, missed or kept for, and a call you took from it, are left as
    /// they are: `endCall(with:)` is for that.
    public func cutOff(_ speakerID: String) {
        let dropped = waiting.filter { $0.isPlainLine && $0.speakerID == speakerID }
        waiting.removeAll { $0.isPlainLine && $0.speakerID == speakerID }
        if let last = dropped.last {
            markHeard(last.messageID, from: speakerID)
        }
        if let speaking, speaking.isPlainLine, speaking.speakerID == speakerID {
            engine.stop()
        }
    }

    /// Whether anything is being said, or waiting to be: a character's
    /// line, a call you took, or the voice conversation's own words. The
    /// voice conversation waits for it to be over before it speaks up.
    public var isSpeaking: Bool {
        speaking != nil || !waiting.isEmpty
    }

    /// Says `text`, the voice conversation's own words, in the `voice`th
    /// voice, once whatever is being said or waiting to be has been, so it
    /// never talks over a character, and returns once it has been said, or
    /// stopped. It is nobody's line: earshot and `cutOff(_:)` leave it,
    /// `stopAnnouncements()` and `hush()` stop it, and it is never kept for
    /// a call.
    public func announce(_ text: String, voice: Int) async {
        let id = nextAnnouncement
        nextAnnouncement += 1
        await withCheckedContinuation { continuation in
            announcements[id] = continuation
            waiting.append(Line(speakerID: "", voice: voice, text: text, messageID: "", announcementID: id))
            sayNext()
        }
    }

    /// Stops the voice conversation's own words, the one being said and
    /// those waiting, as when you start to speak over them.
    public func stopAnnouncements() {
        let dropped = waiting.filter { $0.announcementID != nil }
        waiting.removeAll { $0.announcementID != nil }
        for line in dropped { finishAnnouncement(line) }
        if speaking?.announcementID != nil { engine.stop() }
    }

    /// Tells whoever is waiting for `line`, if it is an announcement, that
    /// it is over.
    private func finishAnnouncement(_ line: Line) {
        guard let id = line.announcementID, let continuation = announcements.removeValue(forKey: id) else { return }
        continuation.resume()
    }

    /// Each character done with its job, with lines you missed, calls you,
    /// or adds them to the call it has already made, and writes it down in
    /// the log.
    private func ring() {
        let done = missed.filter { !working.contains($0.key) && !$0.value.isEmpty }
        // In the characters' order, when several finish at once.
        for (speakerID, lines) in done.sorted(by: { $0.value[0].voice < $1.value[0].voice }) {
            missed[speakerID] = nil
            log?.record(.call, "Called you: " + lines.map(\.text).joined(separator: " "), sessionID: speakerID, name: names[speakerID] ?? speakerID)
            if let index = calls.firstIndex(where: { $0.speakerID == speakerID }) {
                calls[index].lines += lines.map(\.text)
                calls[index].lastMessageID = lines[lines.count - 1].messageID
                // Something new on top of a missed call rings.
                calls[index].isMissed = false
            } else {
                calls.append(Call(speakerID: speakerID, lines: lines.map(\.text), voice: lines[0].voice, lastMessageID: lines[lines.count - 1].messageID))
            }
        }
    }

    /// Leaves a missed call from `speaker` if it finished a job while you
    /// were away and has something to say about it you haven't heard. It
    /// doesn't ring: it waits for you to call back. Written down in the log
    /// as while you were away. With its conversation in front of you
    /// (`inSight`), what it said is read there, and it leaves none.
    private func leaveMissedCall(from speaker: Speaker, voice: Int, inSight: Set<String>) {
        let lines = speaker.finishedWhileAway.compactMap { message -> Line? in
            guard message.kind == .agent else { return nil }
            let text = SpokenText.from(message.text)
            return text.isEmpty ? nil : Line(speakerID: speaker.id, voice: voice, text: text, messageID: message.id)
        }
        guard let last = lines.last,
              !offered.contains(last.messageID),
              lastHeard[speaker.id] != last.messageID,
              !calls.contains(where: { $0.speakerID == speaker.id })
        else { return }
        offered.insert(last.messageID)
        guard !inSight.contains(speaker.id) else {
            markHeard(last.messageID, from: speaker.id)
            return
        }
        calls.append(Call(speakerID: speaker.id, lines: lines.map(\.text), isMissed: true, voice: voice, lastMessageID: last.messageID))
        log?.record(
            .missedCall, "Missed call: " + lines.map(\.text).joined(separator: " "),
            sessionID: speaker.id, name: speaker.name, isWhileAway: true
        )
    }

    /// Remembers `messageID` as the last you heard from `speakerID`, now
    /// and on later launches.
    private func markHeard(_ messageID: String, from speakerID: String) {
        guard lastHeard[speakerID] != messageID else { return }
        lastHeard[speakerID] = messageID
        heardStore.save(lastHeard)
    }

    private func sayNext() {
        guard speaking == nil, !waiting.isEmpty else { return }
        let line = waiting.removeFirst()
        speaking = line
        if line.announcementID == nil {
            markHeard(line.messageID, from: line.speakerID)
        }
        let engine = engine
        Task { [weak self] in
            await engine.say(line.text, voice: line.voice)
            self?.speaking = nil
            self?.finishAnnouncement(line)
            self?.sayNext()
        }
    }
}

/// Where the last reply you heard from each character is kept between
/// launches, by session, so a job you heard out isn't a missed call later.
public protocol HeardRepliesStoring: Sendable {
    func load() -> [String: String]
    func save(_ lastHeard: [String: String])
}

public struct UserDefaultsHeardRepliesStore: HeardRepliesStoring {
    private let key: String

    public init(key: String = "ALife.lastHeardReply") {
        self.key = key
    }

    public func load() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    public func save(_ lastHeard: [String: String]) {
        UserDefaults.standard.set(lastHeard, forKey: key)
    }
}

/// Keeps the replies heard in memory only. For tests and previews.
public final class InMemoryHeardRepliesStore: HeardRepliesStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var lastHeard: [String: String]

    public init(_ lastHeard: [String: String] = [:]) { self.lastHeard = lastHeard }

    public func load() -> [String: String] { lock.withLock { lastHeard } }
    public func save(_ lastHeard: [String: String]) { lock.withLock { self.lastHeard = lastHeard } }
}

/// A character's message as it should sound: its Markdown read as plain
/// prose, without code blocks, links' addresses or bare web addresses.
/// Nothing is left of a message that is all code.
public enum SpokenText {
    public static func from(_ markdown: String) -> String {
        var lines: [String] = []
        var isInCode = false
        for line in markdown.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                isInCode.toggle()
                continue
            }
            guard !isInCode else { continue }
            // Table rules, such as |---|---|, say nothing.
            if !trimmed.isEmpty, trimmed.allSatisfy({ "|-: ".contains($0) }) { continue }
            lines.append(stripMarks(from: trimmed))
        }

        // Each line ends a sentence, unless it ends one already.
        var spoken = ""
        for line in lines where !line.isEmpty {
            if !spoken.isEmpty {
                spoken += ".!?:;,".contains(spoken.last!) ? " " : ". "
            }
            spoken += line
        }
        return spoken
    }

    /// What is said when a reply is mostly code, which isn't read out.
    public static let codeBlockNote = "There's a code block in the conversation."

    /// A character's reply as it is said to you: `from(_:)`, and, if most
    /// of its lines are code, `codeBlockNote` after it, so a reply that is
    /// all code still says where to look rather than nothing.
    public static func reply(_ markdown: String) -> String {
        let spoken = from(markdown)
        guard isMostlyCode(markdown) else { return spoken }
        guard let last = spoken.last else { return codeBlockNote }
        // Joined as from(_:) joins lines.
        return spoken + (".!?:;,".contains(last) ? " " : ". ") + codeBlockNote
    }

    /// Whether more of `markdown`'s lines, blank ones aside, are in code
    /// blocks than out of them.
    static func isMostlyCode(_ markdown: String) -> Bool {
        var code = 0
        var prose = 0
        var isInCode = false
        for line in markdown.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                isInCode.toggle()
                continue
            }
            guard !trimmed.isEmpty else { continue }
            if isInCode { code += 1 } else { prose += 1 }
        }
        return code > prose
    }

    /// How many words of a request's input are said when it is asked out
    /// loud; "read it all" says the rest.
    public static let requestWords = 25

    /// A request for your yes or no, as its character asks it out loud:
    /// "I'd like to run Bash: swift test --package-path ALifeKit. Shall I?",
    /// "I'd like to edit World.swift. Shall I?". Only the first line of its
    /// input, and at most `requestWords` words of it.
    public static func request(_ approval: Approval) -> String {
        "I'd like to \(wish(approval, withInput: true)). Shall I?"
    }

    /// What a request asks for, to be said after "I'd like to" or "wants
    /// to": "run Bash", "edit World.swift", "use WebFetch", and with
    /// `withInput`, the first line of its input after a colon, as in "run
    /// Bash: swift test", at most `requestWords` words of it. A tool that
    /// writes a file is always named with the file.
    public static func wish(_ approval: Approval, withInput: Bool) -> String {
        let line = approval.input.split(whereSeparator: \.isNewline).first.map {
            $0.trimmingCharacters(in: .whitespaces)
        } ?? ""
        // The tools that write a file, by what they do to it.
        let fileTools = ["Edit": "edit", "MultiEdit": "edit", "NotebookEdit": "edit", "Write": "write"]
        if let doing = fileTools[approval.toolName], !line.isEmpty, !line.contains(" ") {
            let file = line.split(separator: "/").last.map(String.init) ?? line
            return "\(doing) \(file)"
        }
        let verb = approval.toolName == "Bash" ? "run" : "use"
        let input = withInput ? firstWords(of: from(line), upTo: requestWords) : ""
        let wish = "\(verb) \(approval.toolName)"
        return input.isEmpty ? wish : "\(wish): \(input)"
    }

    /// The first `count` words of `text`, with "and so on" if there were
    /// more, and without a full stop at the end, which the sentence adds.
    private static func firstWords(of text: String, upTo count: Int) -> String {
        let words = text.split(separator: " ")
        let kept = words.prefix(count).joined(separator: " ")
        let trimmed = kept.trimmingCharacters(in: CharacterSet(charactersIn: ".,;: "))
        return words.count > count ? trimmed + ", and so on" : trimmed
    }

    /// One line without its Markdown: headings, quotes, list bullets,
    /// emphasis, code spans, links and web addresses.
    private static func stripMarks(from line: String) -> String {
        var text = line
        // Headings, quotes and bullets at the start of the line.
        text = text.replacingOccurrences(of: #"^(#{1,6}\s+|>\s*|[-*+]\s+|\d+[.)]\s+)"#, with: "", options: .regularExpression)
        // [words](address) says the words.
        text = text.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"https?://\S*[^\s.,;:!?)]"#, with: "", options: .regularExpression)
        for mark in ["**", "__", "`"] {
            text = text.replacingOccurrences(of: mark, with: "")
        }
        text = text.replacingOccurrences(of: #"\*([^*\s][^*]*)\*"#, with: "$1", options: .regularExpression)
        // Any other star, as in a*life, is a pause rather than "asterisk".
        text = text.replacingOccurrences(of: "*", with: " ")
        // Table cells.
        text = text.replacingOccurrences(of: #"\s*\|\s*"#, with: ", ", options: .regularExpression)
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: ", ").union(.whitespaces))
        text = text.replacingOccurrences(of: #"\s+([,.;:!?])"#, with: "$1", options: .regularExpression)
        return text.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
    }
}

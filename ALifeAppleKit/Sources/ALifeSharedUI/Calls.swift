import ALifeClient
import SwiftUI

/// The first character calling you, with how many more are holding after
/// it, and underneath, buttons to decline or take the call. Once none is
/// ringing, the first missed call, from a character that finished a job
/// while you were away, with buttons to decline it or call it back. The
/// buttons sit under the call rather than beside it, so a narrow phone
/// doesn't squeeze them. The calls are the `narrator`'s, from the
/// environment; without one, there's nothing to show.
public struct IncomingCallBar: View {
    @Environment(ServerConnection.self) private var server
    @Environment(\.narrator) private var narrator
    let take: (String) -> Void
    let decline: (String) -> Void

    /// `take` answers the call from the character with the id it's given,
    /// or calls it back, and `decline` ends it without hearing it.
    public init(take: @escaping (String) -> Void, decline: @escaping (String) -> Void) {
        self.take = take
        self.decline = decline
    }

    public var body: some View {
        if let calls = narrator?.incomingCalls, let first = calls.first {
            let name = server.sessions.first { $0.id == first.speakerID }?.name ?? first.speakerID
            CallBar(tint: .green, backgroundOpacity: 0.15) {
                Image(systemName: "phone.arrow.down.left.fill")
                    .foregroundStyle(.green)
                    .symbolEffect(.wiggle, options: .repeat(.periodic(delay: 0.6)))
                CallText(title: "Incoming call from \(name)",
                         more: calls.count > 1 ? "\(calls.count - 1) more holding" : nil)
            } buttons: {
                DeclineButton(name: name) { decline(first.speakerID) }
                Button {
                    take(first.speakerID)
                } label: {
                    CallButtonLabel(title: "Take", systemImage: "phone.fill")
                }
                .scaledFont(.footnote)
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .accessibilityHint("Plays what \(name) said while you were away")
            }
        } else if let calls = narrator?.missedCalls, let first = calls.first {
            let name = server.sessions.first { $0.id == first.speakerID }?.name ?? first.speakerID
            CallBar(tint: .red, backgroundOpacity: 0.1) {
                Image(systemName: "phone.arrow.down.left.fill")
                    .foregroundStyle(.red)
                CallText(title: "Missed call from \(name)",
                         more: calls.count > 1 ? "\(calls.count - 1) more missed" : nil)
            } buttons: {
                DeclineButton(name: name) { decline(first.speakerID) }
                Button {
                    take(first.speakerID)
                } label: {
                    CallButtonLabel(title: "Call back", systemImage: "phone.arrow.up.right.fill")
                }
                .scaledFont(.footnote)
                .buttonStyle(.bordered)
                .tint(.green)
                .accessibilityHint("Plays what \(name) had to say about the job it finished while you were away")
            }
        }
    }
}

/// The call you took, while the character is telling you what you missed,
/// with a red button underneath to hang up. Hanging up stops it mid-sentence
/// and lets the rest go, and the character goes back to what it was doing;
/// what it says in a job it is on now still calls you once that job is done.
public struct OngoingCallBar: View {
    @Environment(ServerConnection.self) private var server
    @Environment(\.narrator) private var narrator

    public init() {}

    public var body: some View {
        if let id = narrator?.callInProgress {
            let name = server.sessions.first { $0.id == id }?.name ?? id
            CallBar(tint: .green, backgroundOpacity: 0.15) {
                Image(systemName: "phone.connection.fill")
                    .foregroundStyle(.green)
                    .symbolEffect(.variableColor.iterative, options: .repeating)
                CallText(title: "On a call with \(name)", more: nil)
            } buttons: {
                Button(role: .destructive) {
                    narrator?.endCall(with: id)
                } label: {
                    CallButtonLabel(title: "Hang up", systemImage: "phone.down.fill")
                }
                .scaledFont(.footnote)
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .accessibilityHint("Stops \(name) telling you what you missed")
            }
        }
    }
}

/// The red button that declines a call, ringing or missed.
struct DeclineButton: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(role: .destructive, action: action) {
            CallButtonLabel(title: "Decline", systemImage: "phone.down.fill")
        }
        .scaledFont(.footnote)
        .buttonStyle(.bordered)
        .tint(.red)
        .accessibilityHint("Ends the call from \(name) without hearing it")
    }
}

/// A call, ringing or missed: who it's from on top, read by VoiceOver as one,
/// and its buttons in a row underneath, sharing the width, each reachable on
/// its own.
private struct CallBar<Caller: View, Buttons: View>: View {
    let tint: Color
    let backgroundOpacity: Double
    @ViewBuilder let caller: Caller
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                caller
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 8) {
                buttons
            }
        }
        .padding(8)
        .background(tint.opacity(backgroundOpacity), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Who's calling, and how many more are holding or were missed after them.
private struct CallText: View {
    let title: String
    let more: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .scaledFont(.footnote, weight: .bold)
            if let more {
                Text(more)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A call button's label, on one line, stretched so the buttons in a row
/// share its width evenly.
private struct CallButtonLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
    }
}

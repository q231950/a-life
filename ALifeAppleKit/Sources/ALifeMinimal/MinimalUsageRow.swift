import ALifeClient
import ALifeSharedUI
import SwiftUI

/// The 5-hour usage window at the foot of the list: how much of it is used,
/// as a ring and in words, and how long until it resets, "42% of 5-hour
/// usage · resets in 2h 14m". A reading over half an hour old is dimmed and
/// says when it was taken. It isn't there while there's no window going, as
/// the lot's usage panel decides too.
///
/// It is brought up to date once a minute, for the countdown, on its own:
/// nothing else in the list is drawn again for it.
struct MinimalUsageRow: View {
    @Environment(ServerConnection.self) private var server

    var body: some View {
        let usage = server.usage
        TimelineView(.everyMinute) { context in
            if let window = usage.currentWindow(at: context.date) {
                MinimalUsageLine(window: window, date: context.date)
            }
        }
    }
}

/// What the usage row says of `window` at `date`.
struct MinimalUsageLine: View {
    let window: UsageWindow
    let date: Date

    var body: some View {
        let stale = window.isStale(at: date)
        HStack(spacing: 10) {
            UsageRing(window: window)
            VStack(alignment: .leading, spacing: 1) {
                Text(window.percent.map { "\($0)% of 5-hour usage" } ?? "5-hour usage")
                    .scaledFont(.footnote)
                Text(detail(stale: stale))
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .opacity(stale ? 0.55 : 1)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(stale: stale))
    }

    private var asOf: String {
        "as of \(window.readAt.formatted(date: .omitted, time: .shortened))"
    }

    private func detail(stale: Bool) -> String {
        let resets = window.countdown(at: date).map { "Resets in \($0)" } ?? "Resetting"
        return stale ? "\(resets) · \(asOf)" : resets
    }

    private func accessibilityText(stale: Bool) -> String {
        var text = "Usage: " + (window.percent.map { "\($0) percent" } ?? "unknown")
        if let countdown = window.spokenCountdown(at: date) { text += ", resets in \(countdown)" }
        if stale { text += ", \(asOf)" }
        return text
    }
}

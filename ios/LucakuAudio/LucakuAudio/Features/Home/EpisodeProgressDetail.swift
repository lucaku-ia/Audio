import SwiftUI

/// The machinery of an episode being made: the three steps, the countdown,
/// and the research/ready window.
///
/// This used to live inside `HomeTopCard` and render on Home every morning,
/// which is what the founder was looking at when they said Home "has so many
/// things in one display". Three checkbox rows, a ticking clock and a two-line
/// schedule sentence are a progress report, not a reason to open the app —
/// Home needs to say *there is an episode, here is Play* and get out of the
/// way.
///
/// So it moved here and is mounted by Profile's "Your episode" section, where
/// someone goes precisely when they want to know what the thing is doing.
/// `HomeTopCard` still composes it when `compact == false`, which keeps the
/// previews and any non-Home caller honest.
struct EpisodeProgressDetail: View {
    let state: HomeTopState
    var topicsCount: Int = 0
    var eta: Date?
    /// Set while a generation started from this device is running.
    var generatingSince: Date?
    /// "Start now" — omitted (with the button) when the caller has no action.
    var onGenerate: (() -> Void)?

    private var topicsPhrase: String { "\(topicsCount) topic\(topicsCount == 1 ? "" : "s")" }
    private var showsSteps: Bool { state == .firstDay || state == .onItsWay }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if showsSteps { steps }
            if state == .generating { countdown }
            if state == .onItsWay || state == .notStarted, let eta { flowLine(eta: eta) }
        }
    }

    /// Researching N topics -> Writing your script -> Recording your voice.
    private var steps: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            let current = stepIndex(at: context.date)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(["Researching \(topicsPhrase)", "Writing your script", "Recording your voice"].enumerated()), id: \.offset) { index, text in
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(index < current ? LucakuColor.primaryFill : Color.clear)
                                .overlay(Circle().strokeBorder(index < current ? Color.clear : (index == current ? LucakuColor.textPrimary : LucakuColor.border), lineWidth: index == current ? 2 : 1.5))
                            if index < current {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(LucakuColor.onPrimaryFill)
                            }
                        }
                        .frame(width: 22, height: 22)
                        Text(text)
                            .font(.system(size: 15, weight: index == current ? .bold : .medium))
                            .foregroundStyle(LucakuColor.textPrimary)
                    }
                    .opacity(index <= current ? 1 : 0.5)
                }
            }
            .padding(.leading, 4)
        }
    }

    private func stepIndex(at date: Date) -> Int {
        guard let eta else { return 0 }
        let left = max(0, eta.timeIntervalSince(date))
        let p = min(0.99, max(0, 1 - left / 120))
        return p < 0.45 ? 0 : (p < 0.8 ? 1 : 2)
    }

    /// Countdown once generation has started (about two minutes).
    private var countdown: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = generatingSince.map { context.date.timeIntervalSince($0) } ?? 0
            let left = max(0, 120 - Int(elapsed))
            Text(left > 0 ? "About \(HomeFormat.clock(left)) left" : "Almost there…")
                .font(.system(size: 15, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(LucakuColor.textPrimary)
        }
    }

    /// "Research starts at 13:30 and will be ready at 14:30" + Start now.
    private func flowLine(eta: Date) -> some View {
        let start = eta.addingTimeInterval(-3600)
        let started = Date() >= start
        return HStack(alignment: .center, spacing: 8) {
            Text(started
                 ? "Research started at \(HomeFormat.shortTime(start)) and will be ready at \(HomeFormat.shortTime(eta))."
                 : "Research starts at \(HomeFormat.shortTime(start)) and will be ready at \(HomeFormat.shortTime(eta)).")
                .font(LucakuTypography.footnote)
                .foregroundStyle(LucakuColor.textSecondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if state == .onItsWay, let onGenerate {
                Button(action: onGenerate) {
                    Text("Start now")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(LucakuColor.textPrimary)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

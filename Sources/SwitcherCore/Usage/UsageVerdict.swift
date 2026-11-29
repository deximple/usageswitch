import Foundation

/// One limit on course to run out before it resets. No rule of its own: it is the forecast the
/// app already makes — two readings a few minutes apart (`UsagePace`), else the limit's own
/// average so far (`UsageForecast`) — put where a row, a heading and a terminal can all read it.
public struct UsageVerdict: Equatable, Sendable {
    /// The limit it is about (`UsagePriority.key`).
    public let windowKey: String
    /// When the limit runs out.
    public let at: Date
    public let basis: SuggestionOutlook.Basis
    /// As near as a reset written bold: under an hour on a short limit, under a day on a long one
    /// (`ResetEmphasisSettings`). Twenty minutes and two days are not said with the same weight.
    public let stressed: Bool

    public init(windowKey: String, at: Date, basis: SuggestionOutlook.Basis, stressed: Bool) {
        self.windowKey = windowKey
        self.at = at
        self.basis = basis
        self.stressed = stressed
    }

    /// The verdict on one limit of `usage`, or nil when there is none to give:
    /// - a reading that is not current forecasts nothing, and a spent limit is out, not running out;
    /// - a limit held by a longer spent one cannot be drawn on (`UsageLimitHold`);
    /// - a measured pace is said at any level, as the row says it; the average only while the
    ///   limit is above the warning line, where its colour and mark do not already speak.
    ///
    /// For a limit with room this is the run-out the Guide's outlook lists
    /// (`SuggestionOutlook.runOuts`). The outlook is a list of what to plan around, so it leaves a
    /// limit at the warning line to the attention list and drops a run-out under a minute away; a
    /// row still says both.
    public static func of(_ window: UsageWindow, in usage: AccountUsage, pace: UsagePace.Reading?,
                          now: Date, warnAt: Double,
                          emphasis: ResetEmphasisSettings = .standard) -> UsageVerdict? {
        guard UsagePresentations.windowDisplay(usage, window, now: now) == .current,
              !UsageBarPalette.isUsedUp(usedPercent: window.usedPercent),
              !UsageLimitHold.isHeld(window, among: usage.windows, now: now) else { return nil }
        let measured = pace.flatMap { UsagePace.runsOutEarly($0, window: window) }
        let averaged = UsageBarPalette.isAtWarningLine(usedPercent: window.usedPercent, warnAt: warnAt)
            ? nil : UsageForecast.projection(window, now: now)?.runsOutAt
        guard let at = measured ?? averaged else { return nil }

        let timeToReset = window.resetsAt.map { $0.timeIntervalSince(now) } ?? .infinity
        let bold = ResetEmphasis.thresholds(for: window, timeLeft: timeToReset, emphasis).nearest
        return UsageVerdict(windowKey: UsagePriority.key(usage, window), at: at,
                            basis: measured != nil ? .recentPace : .windowAverage,
                            stressed: at.timeIntervalSince(now) < bold)
    }

    /// A heading that stands over several limits carries one verdict: the earliest.
    public static func earliest(_ verdicts: [UsageVerdict]) -> UsageVerdict? {
        verdicts.min { $0.at != $1.at ? $0.at < $1.at : $0.windowKey < $1.windowKey }
    }
}

extension UsageText {
    /// The time to a forecast moment, in the menu's short form. A forecast is not known to the
    /// minute: past three hours the minutes are left off (`3h`, `2d 6h`).
    public static func forecastCountdown(to moment: Date, from now: Date) -> String {
        let seconds = moment.timeIntervalSince(now)
        guard seconds.isFinite, seconds >= 3 * 3600 else { return compactCountdown(to: moment, from: now) }
        let wholeHours = (seconds / 3600).rounded(.down) * 3600
        return compactCountdown(to: now.addingTimeInterval(wholeHours), from: now)
    }
}

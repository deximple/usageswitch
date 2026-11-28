import Foundation

/// When a reset time is stressed, and how near "near" is. A setting: the thresholds and the mode
/// are the user's to change; which step a row is on is worked out here (`ResetEmphasis.step`).
public struct ResetEmphasisSettings: Equatable, Sendable {
    public enum Mode: String, CaseIterable, Sendable {
        /// Every reset time is written the same.
        case off
        /// The nearer the reset, the stronger it is written.
        case resetNear
        /// Only a limit at the warning line has its reset time stressed.
        case limitLow
    }

    /// A reset nearer than each of these is one step stronger. Seconds; each is "under".
    public struct Thresholds: Equatable, Sendable {
        public let near: TimeInterval
        public let nearer: TimeInterval
        public let nearest: TimeInterval

        public init(near: TimeInterval, nearer: TimeInterval, nearest: TimeInterval) {
            self.near = near
            self.nearer = nearer
            self.nearest = nearest
        }
    }

    public let mode: Mode
    /// For a limit longer than a day: weekly, monthly.
    public let long: Thresholds
    /// For a limit of a day or less: a session, a day.
    public let short: Thresholds

    public init(mode: Mode, long: Thresholds, short: Thresholds) {
        self.mode = mode
        self.long = long
        self.short = short
    }

    /// 3d · 2d · 1d for a long limit, 2h · 1h 30m · 1h for a short one.
    public static let standard = ResetEmphasisSettings(
        mode: .resetNear,
        long: Thresholds(near: 3 * 86_400, nearer: 2 * 86_400, nearest: 86_400),
        short: Thresholds(near: 2 * 3600, nearer: 5400, nearest: 3600))
}

/// How strongly a row writes the time to its reset. The step is a value, so every surface that
/// shows the row stresses the same reset times; what a step looks like — brightness and weight,
/// never a colour, which says only how much is left — is the surface's own.
public enum ResetEmphasis {
    public enum Step: String, CaseIterable, Sendable {
        /// Nothing is stressed: the plain secondary text every reset time has with emphasis off.
        case plain
        /// Far off: the faintest.
        case far
        /// Getting near: a little clearer.
        case near
        /// Nearer: body ink.
        case nearer
        /// The nearest: body ink, bold.
        case nearest
    }

    /// A reset this far away or farther cannot be a session's: no session is longer.
    static let longestSession: TimeInterval = 5 * 3600

    /// The step for `window`, one of the account's `windows`. `atWarning` is the row's own level —
    /// the bar's, which keeps a warning until what is left has clearly recovered.
    public static func step(_ window: UsageWindow, among windows: [UsageWindow], atWarning: Bool,
                            now: Date, settings: ResetEmphasisSettings = .standard) -> Step {
        guard settings.mode != .off, let resetsAt = window.resetsAt else { return .plain }
        let timeLeft = resetsAt.timeIntervalSince(now)
        guard timeLeft > 0 else { return .plain }
        // Its reset changes nothing while the longer limit over it is spent.
        let held = UsageLimitHold.isHeld(window, among: windows, now: now)

        switch settings.mode {
        case .off:
            return .plain
        case .limitLow:
            return atWarning && !held ? .nearest : .plain
        case .resetNear:
            if held { return .far }
            let step = Self.step(timeLeft: timeLeft, thresholds: thresholds(for: window, timeLeft: timeLeft, settings))
            // On a spent limit the one thing to read is when it can be used again: never dimmed.
            let spent = UsageBarPalette.isUsedUp(usedPercent: window.usedPercent)
            return spent && (step == .far || step == .near) ? .nearer : step
        }
    }

    /// The thresholds a limit is read by: the long ones for a limit longer than a day, the short
    /// ones for a day or less. A limit that does not say how long it is goes by its reset.
    static func thresholds(for window: UsageWindow, timeLeft: TimeInterval,
                           _ settings: ResetEmphasisSettings) -> ResetEmphasisSettings.Thresholds {
        let long = window.durationMinutes.map { $0 > 1440 } ?? (timeLeft >= longestSession)
        return long ? settings.long : settings.short
    }

    private static func step(timeLeft: TimeInterval, thresholds: ResetEmphasisSettings.Thresholds) -> Step {
        if timeLeft < thresholds.nearest { return .nearest }
        if timeLeft < thresholds.nearer { return .nearer }
        return timeLeft < thresholds.near ? .near : .far
    }
}

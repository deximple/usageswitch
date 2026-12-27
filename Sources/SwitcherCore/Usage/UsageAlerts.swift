import Foundation

/// Which windows just crossed the warning threshold. Pure state transitions — the app layer
/// decides how to deliver them. Every line here is read off the whole percent the row shows
/// (`UsageBarPalette.isAtWarningLine`), so an alert fires on the reading that turns the bar. A key
/// leaves the dedup set once the window drops back under `threshold - hysteresis` or goes stale,
/// so a refill arms the alert again. A read that fails says nothing about the window, so it
/// leaves that account's keys as they are.
public enum UsageAlerts {
    /// Five points below the threshold re-arms an alert, so a tiny refill doesn't re-fire it:
    /// under a 20% warning line the row has to read 26% or more.
    public static let hysteresis = 5.0

    /// A stored mark counts for a window unless the two resets are known to differ (`UsageCycle.sameReset`) —
    /// a different reset time is a different billing cycle and deserves a fresh warning.
    public static let sameCycleTolerance = UsageCycle.resetTolerance

    /// What a warned window looked like when the mark was taken.
    public struct Mark: Codable, Equatable, Sendable {
        public var resetsAt: Date?
        /// The saved account the default CLI was signed in as when it read the limit; it can be another one by the
        /// next read. In memory only: the file names no account but by its keys.
        public var account: String?
        public init(resetsAt: Date? = nil, account: String? = nil) { self.resetsAt = resetsAt; self.account = account }

        private enum CodingKeys: String, CodingKey { case resetsAt }

        /// Whether it still counts for `window` of `usage`. A mark or a reading without a reset names no other cycle.
        fileprivate func holds(for window: UsageWindow, of usage: AccountUsage) -> Bool {
            if let account, let current = usage.defaultCLIAccountID, account != current { return false }
            return UsageCycle.sameReset(resetsAt, window.resetsAt) ?? true
        }
    }

    public struct Alert: Equatable, Sendable {
        /// The pinned-row key — also the notification identifier's seed.
        public let key: String
        public let usage: AccountUsage
        public let window: UsageWindow
        /// true when the row reads 0% (used up), false when it only crossed `threshold`.
        public let emptied: Bool
    }

    /// Returns the alerts to raise now and the marks to keep for the next refresh.
    /// `unreadPrefix` names accounts this round did not read at all (their ids start with it): a row
    /// missing for that reason is not an account that went away, so its marks stay. `standIns` are the
    /// readings the list has no row for, each with the one its row shows (`ClaudeDefaultCLI.standIns`):
    /// one sign-in read twice warns once, for the reading on the row, and is then marked on both.
    public static func update(usages: [AccountUsage], threshold: Double, alerted: [String: Mark],
                              standIns: [String: String] = [:], now: Date, unreadPrefix: String? = nil)
        -> (alerts: [Alert], alerted: [String: Mark]) {
        var next: [String: Mark] = [:]
        var alerts: [Alert] = []
        if let unreadPrefix {
            // Only for accounts that really are missing: one read this round is judged by its reading.
            let read = usages.map { $0.id + "/" }
            for (key, mark) in alerted where key.hasPrefix(unreadPrefix) && !read.contains(where: key.hasPrefix) {
                if mark.resetsAt.map({ $0 <= now }) != true { next[key] = mark }
            }
        }
        let rows = usages.filter { standIns[$0.id] == nil }
        for usage in rows where usage.state != .ok {
            let prefix = usage.id + "/"
            for (key, mark) in alerted where key.hasPrefix(prefix) {
                // A mark whose reset already passed describes a dead cycle — drop it.
                if mark.resetsAt.map({ $0 <= now }) != true { next[key] = mark }
            }
        }
        for usage in rows where usage.state == .ok {
            for window in usage.windows where !window.isStale(now: now) {
                let key = UsagePriority.key(usage, window)
                let stored = alerted[key]
                let sameCycle = stored?.holds(for: window, of: usage) ?? false
                if UsageBarPalette.isAtWarningLine(usedPercent: window.usedPercent, warnAt: threshold) {
                    next[key] = Mark(resetsAt: window.resetsAt, account: usage.defaultCLIAccountID)
                    if !sameCycle {
                        alerts.append(Alert(key: key, usage: usage, window: window,
                                            emptied: UsageBarPalette.isUsedUp(usedPercent: window.usedPercent)))
                    }
                } else if UsageBarPalette.isAtWarningLine(usedPercent: window.usedPercent,
                                                          warnAt: threshold - hysteresis),
                          sameCycle, let stored {
                    // Still close to the line: keep it spent until it clearly recovers.
                    next[key] = stored
                }
            }
        }
        for (other, shown) in standIns {
            let account = usages.first { $0.id == other }?.defaultCLIAccountID
            for (key, mark) in next where key.hasPrefix(shown + "/") {
                next[other + key.dropFirst(shown.count)] = Mark(resetsAt: mark.resetsAt, account: account)
            }
        }
        return (alerts, next)
    }
}

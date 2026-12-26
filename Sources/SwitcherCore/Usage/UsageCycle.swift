import Foundation

/// How an earlier and a later reading of one limit sit in that limit's cycles. The forecast, the alerts
/// and the bars all ask here whether two reset times are one cycle, so they cannot disagree. The Guide's
/// learning log (`SuggestionStateTracker`) still compares resets itself.
///
/// It compares numbers only. Whether both readings are of one sign-in is the caller's to know
/// (`UsagePaceTracker`): another account's limit can look like one that started over early.
public enum UsageCycle {
    /// One reading of one limit, as far as its cycle is concerned.
    public struct Point: Equatable, Sendable {
        public let at: Date
        public let usedPercent: Double
        public let resetsAt: Date?
        public let durationMinutes: Int?

        public init(at: Date, usedPercent: Double, resetsAt: Date?, durationMinutes: Int?) {
            self.at = at
            self.usedPercent = usedPercent
            self.resetsAt = resetsAt
            self.durationMinutes = durationMinutes
        }
    }

    public enum Relation: String, CaseIterable, Sendable {
        /// One cycle, or a limit that is still waiting for its first use.
        case same
        /// The same reset with less used: cleared in place.
        case cleared
        /// The earlier reading's reset has come; this is a later cycle.
        case next
        /// A later cycle before the earlier reading's reset came: a limit reset was used, or the vendor gave one.
        case restarted
        /// The two say nothing about each other.
        case unknown
    }

    /// Two resets this close are one reset. Vendors round them, and one counted from "now" moves
    /// between two reads.
    public static let resetTolerance: TimeInterval = 600
    /// How long before its announced reset a limit may start over and still be on time.
    public static let earlyTolerance: TimeInterval = 120
    /// On the same reset, a fall this small is rounding.
    public static let roundingNoise = 1.0
    /// An unused limit that says it resets one whole length from now has not begun; this close counts.
    public static let waitingTolerance: TimeInterval = 60
    /// Longer lengths are nominal (a month is 28 to 31 days), so "one length from now" says nothing.
    static let longestWaitingMinutes = 10080

    /// Whether two reset times are one reset. nil when either is not known: each caller says what that means.
    public static func sameReset(_ first: Date?, _ second: Date?) -> Bool? {
        guard let first, let second else { return nil }
        return abs(second.timeIntervalSince(first)) <= resetTolerance
    }

    /// The limit's clock starts with its first use: until then the vendor answers "one length from now",
    /// a reset that moves with every read.
    public static func isWaiting(_ point: Point) -> Bool {
        guard point.usedPercent == 0, let resetsAt = point.resetsAt, let minutes = point.durationMinutes,
              (1...longestWaitingMinutes).contains(minutes) else { return false }
        return abs(resetsAt.timeIntervalSince(point.at) - TimeInterval(minutes) * 60) <= waitingTolerance
    }

    /// The rules are asked in this order; the first that fits answers.
    public static func relation(_ before: Point, _ after: Point) -> Relation {
        // 0. Numbers that can be compared at all, read in this order.
        guard isPercent(before.usedPercent), isPercent(after.usedPercent), after.at >= before.at,
              let old = before.resetsAt, let new = after.resetsAt else { return .unknown }
        let shift = new.timeIntervalSince(old)
        let sameLength = before.durationMinutes == after.durationMinutes
        // 1. A waiting limit's reset moves with the clock, up to the moment it is first used.
        //    Asked before 4: after a long gap that moving reset has "come" without a cycle ending.
        if sameLength, isWaiting(before),
           shift >= -resetTolerance, shift <= after.at.timeIntervalSince(before.at) + resetTolerance {
            return .same
        }
        // 2. One reset.
        if abs(shift) <= resetTolerance {
            guard sameLength else { return .unknown }
            return before.usedPercent - after.usedPercent > roundingNoise ? .cleared : .same
        }
        // 3. An earlier reset than the one announced is no cycle this can name.
        guard shift > 0 else { return .unknown }
        // 4. The old reset came. The length may differ: a month is as long as the calendar says.
        if old <= after.at.addingTimeInterval(earlyTolerance) { return .next }
        // 5. It had not, and there is less used. Two signs agree, so any fall counts.
        return sameLength && after.usedPercent < before.usedPercent ? .restarted : .unknown
    }

    private static func isPercent(_ value: Double) -> Bool { value.isFinite && (0...100).contains(value) }
}

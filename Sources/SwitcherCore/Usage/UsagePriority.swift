import Foundation

/// Buckets every reported window into the Priority view's three sections.
public enum UsagePriority {
    /// One window of one account, for one Priority row.
    public struct Row: Equatable, Sendable {
        /// `"<usage.id>/<kind>/<scope ?? "")"` — what a pin holds on to.
        public let key: String
        public let usage: AccountUsage
        public let window: UsageWindow
    }

    public struct Sections: Equatable, Sendable {
        public var pinned: [Row]
        public var runningOut: [Row]
        public var usedUp: [Row]

        public init(pinned: [Row], runningOut: [Row], usedUp: [Row]) {
            self.pinned = pinned; self.runningOut = runningOut; self.usedUp = usedUp
        }
    }

    public static func key(_ usage: AccountUsage, _ window: UsageWindow) -> String {
        "\(usage.id)/\(window.kind.rawValue)/\(window.scope ?? "")"
    }

    /// `key` as the list has it: a limit of a reading without a row (`ClaudeDefaultCLI.standIns`) is the same limit
    /// of the reading its row shows.
    static func onItsRow(_ key: String, _ standIns: [String: String]) -> String {
        guard let own = standIns.first(where: { key.hasPrefix($0.key + "/") }) else { return key }
        return own.value + key.dropFirst(own.key.count)
    }

    /// The pinned limits as the list has them.
    public static func pins(_ pins: [String], standIns: [String: String]) -> Set<String> {
        Set(pins.map { onItsRow($0, standIns) })
    }

    /// `pins` once the limit `key` of a row is pinned or taken off, whichever of the row's readings it was pinned on.
    public static func toggling(_ key: String, in pins: [String], standIns: [String: String]) -> [String] {
        let others = pins.filter { onItsRow($0, standIns) != key }
        return others.count < pins.count ? others : (pins + [key]).sorted()
    }

    /// Pinned windows appear under Pinned only, stale or not. The rest go by the whole percent the
    /// row shows, like its bar: a row that reads 0% with the reset still ahead is Used Up, one at
    /// the `runningOutAt` warning line or past it is Running Out. A stale window (reset passed)
    /// claims nothing — its number no longer says where the window stands.
    public static func sections(_ usages: [AccountUsage], pins: Set<String>, now: Date,
                                runningOutAt: Double = 80) -> Sections {
        var pinned: [Row] = []
        var runningOut: [Row] = []
        var usedUp: [Row] = []
        for usage in usages {
            for window in usage.windows {
                let row = Row(key: key(usage, window), usage: usage, window: window)
                if pins.contains(row.key) {
                    pinned.append(row)
                } else if UsageBarPalette.isUsedUp(usedPercent: window.usedPercent) {
                    if let resetsAt = window.resetsAt, resetsAt > now { usedUp.append(row) }
                } else if UsageBarPalette.isAtWarningLine(usedPercent: window.usedPercent, warnAt: runningOutAt),
                          !window.isStale(now: now) {
                    runningOut.append(row)
                }
            }
        }
        let byUse = { (a: Row, b: Row) in a.window.usedPercent > b.window.usedPercent }
        return Sections(pinned: pinned.sorted(by: byUse), runningOut: runningOut.sorted(by: byUse),
                        usedUp: usedUp.sorted(by: byUse))
    }
}

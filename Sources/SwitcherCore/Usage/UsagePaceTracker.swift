import Foundation

/// How fast every listed limit drains, from each account's previous good reading. Memory only: a
/// restart starts over.
public struct UsagePaceTracker: Sendable {
    /// By `UsagePriority.key`; only rows whose numbers are current have one.
    public private(set) var readings: [String: UsagePace.Reading] = [:]
    /// The last good reading of each row, by `AccountUsage.id`.
    private var rows: [String: Row] = [:]

    private struct Row: Sendable {
        let readAt: Date
        let loginKey: String?
        let samples: [String: UsagePace.Sample]
        /// What was said of its limits; `readings` has nothing while the row has no current numbers.
        let said: [String: UsagePace.Reading]
    }

    public init() {}

    /// Takes in what is listed now; `provider` narrows it to one tool while slower tools are still
    /// being read. A reading it already has changes nothing, so the same one may arrive again. A row
    /// that is gone is dropped; one without current numbers has no speed but keeps its last good reading, which
    /// its age rules out on its own.
    public mutating func update(_ usages: [AccountUsage], provider: UsageProvider? = nil) {
        let scope = provider.map { $0.rawValue + ":" } ?? ""
        let listed = usages.filter { provider == nil || $0.provider == provider }
        let ids = Set(listed.map(\.id))
        rows = rows.filter { !$0.key.hasPrefix(scope) || ids.contains($0.key) }
        var next = readings.filter { !$0.key.hasPrefix(scope) }
        for usage in listed where usage.state == .ok {
            // A login that came, went or changed is another one: nothing before it counts.
            let before = rows[usage.id].flatMap { $0.loginKey == usage.loginKey ? $0 : nil }
            if let before, before.readAt == usage.readAt {
                next.merge(before.said) { $1 }
                continue
            }
            let continues = before.map { Self.continues($0, usage) } ?? false
            var samples: [String: UsagePace.Sample] = [:]
            var said: [String: UsagePace.Reading] = [:]
            for window in usage.windows {
                let key = UsagePriority.key(usage, window)
                let last = before?.samples[key]
                let relation = last.map { Self.relation($0, window, at: usage.readAt) }
                let previous = continues ? last : nil
                if let previous, relation == .same,
                   usage.readAt.timeIntervalSince(previous.at) < UsagePace.minimumSampleGap {
                    // Too soon after the last one to measure. What was said still holds, unless more has
                    // been used since: then only a warning does.
                    let verdict = before?.said[key] ?? .unknown
                    let climbed = window.usedPercent > previous.usedPercent
                    samples[key] = previous
                    said[key] = climbed && UsagePace.runsOutEarly(verdict, window: window) == nil ? .unknown : verdict
                    continue
                }
                if last == nil, let before, usage.readAt.timeIntervalSince(before.readAt) < UsagePace.minimumSampleGap {
                    // The last answer left nothing to measure from; the same one asked again at once does not either.
                    said[key] = before.said[key]
                    continue
                }
                guard relation != .cleared else {
                    // Less used on a reset that did not move can be one bad answer: nothing is said or measured from it.
                    said[key] = .unknown
                    continue
                }
                said[key] = UsagePace.reading(window, previous: previous, now: usage.readAt,
                                              identityKey: usage.id)
                guard let resetsAt = window.resetsAt, resetsAt > usage.readAt,
                      let anchor = UsagePace.anchor(for: window, previous: previous, now: usage.readAt,
                                                    identityKey: usage.id) else { continue }
                samples[key] = UsagePace.Sample(
                    at: usage.readAt, usedPercent: window.usedPercent, identityKey: usage.id,
                    resetsAt: resetsAt, durationMinutes: window.durationMinutes,
                    anchorAt: anchor.at, anchorPercent: anchor.percent)
            }
            next.merge(said) { $1 }
            rows[usage.id] = Row(readAt: usage.readAt, loginKey: usage.loginKey, samples: samples, said: said)
        }
        readings = next
    }

    /// A tool that was disconnected or uninstalled leaves nothing behind.
    public mutating func forget(_ provider: UsageProvider) {
        let prefix = provider.rawValue + ":"
        rows = rows.filter { !$0.key.hasPrefix(prefix) }
        readings = readings.filter { !$0.key.hasPrefix(prefix) }
    }

    /// The row was connected to something else: what it read before no longer counts.
    public mutating func forget(rowID: String) {
        rows[rowID] = nil
        readings = readings.filter { !$0.key.hasPrefix(rowID + "/") }
    }

    /// Whether `usage` is of the sign-in the row had before, given the same `loginKey`. When neither
    /// reading says whose it is, its limits have to: none may contradict its earlier reading, and one
    /// whose cycle had begun must still be in that cycle (one longer than a week always counts as begun).
    /// A limit that does not say how long it is confirms nothing: it may start over for every account at
    /// one moment, as Copilot's month does.
    private static func continues(_ before: Row, _ usage: AccountUsage) -> Bool {
        if usage.loginKey != nil { return true }
        if usage.provider == .copilot { return false }
        var confirmed = false
        for window in usage.windows where window.resetsAt != nil {
            guard let sample = before.samples[UsagePriority.key(usage, window)] else { continue }
            switch relation(sample, window, at: usage.readAt) {
            case .same: if sample.durationMinutes != nil, !UsageCycle.isWaiting(point(sample)) { confirmed = true }
            case .next: break
            case .cleared, .restarted, .unknown: return false
            }
        }
        return confirmed
    }

    private static func relation(_ before: UsagePace.Sample, _ window: UsageWindow, at readAt: Date) -> UsageCycle.Relation {
        UsageCycle.relation(point(before), UsageCycle.Point(at: readAt, usedPercent: window.usedPercent,
                                                            resetsAt: window.resetsAt, durationMinutes: window.durationMinutes))
    }

    private static func point(_ sample: UsagePace.Sample) -> UsageCycle.Point {
        UsageCycle.Point(at: sample.at, usedPercent: sample.usedPercent,
                         resetsAt: sample.resetsAt, durationMinutes: sample.durationMinutes)
    }
}

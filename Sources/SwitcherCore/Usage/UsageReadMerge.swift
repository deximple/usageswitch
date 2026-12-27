import Foundation

/// What a row shows after a re-read: the new reading, or the numbers it had with the failed read noted
/// beside them. Merging one reading twice changes nothing.
public enum UsageReadMerge {
    public static func merged(_ fresh: AccountUsage, onto previous: AccountUsage?,
                              asked: Bool = false, now: Date) -> AccountUsage {
        guard let problem = fresh.problem, let previous, previous.id == fresh.id else { return fresh }
        let attempt = UsageAttempt(at: fresh.readAt, state: fresh.state,
                                   asked: asked || previous.attempt?.asked == true,
                                   namedAt: fresh.historyLogin != nil ? fresh.readAt : previous.attempt?.namedAt)
        if problem.rule.holdsValue, isCurrent(previous, now: now), !isAnotherSignIn(fresh, than: previous) {
            var held = previous
            held.attempt = attempt
            // The read the numbers came from may not have said which saved account they are of.
            held.defaultCLIAccountID = fresh.defaultCLIAccountID ?? previous.defaultCLIAccountID
            return held
        }
        var kept = fresh.retainingWindows(from: previous, now: now)
        if !kept.windows.isEmpty { kept.attempt = attempt }
        return kept
    }

    private static func isCurrent(_ usage: AccountUsage, now: Date) -> Bool {
        usage.state == .ok && usage.standsForNow(at: now) && usage.windows.contains { !$0.isStale(now: now) }
    }

    /// Whether the two reads are known to be of one sign-in: made with the same one, or naming the same person.
    static func isSameSignIn(_ fresh: AccountUsage, _ previous: AccountUsage) -> Bool {
        guard sameKind(fresh, previous) else { return false }
        if let mark = fresh.signInMark, mark == previous.signInMark { return true }
        guard let login = fresh.historyLogin else { return false }
        return login == previous.historyLogin
    }

    /// Whether the new read says whose it is and that is not known to be the earlier one's. A read
    /// that could not say — the sign-in was not readable, `claude auth status` failed — is not another's.
    private static func isAnotherSignIn(_ fresh: AccountUsage, than previous: AccountUsage) -> Bool {
        guard !isSameSignIn(fresh, previous) else { return false }
        return (fresh.signInMark ?? fresh.historyLogin) != nil || !sameKind(fresh, previous)
    }

    /// A subscription and an API key are two sign-ins; a read that could not tell which is neither's.
    private static func sameKind(_ a: AccountUsage, _ b: AccountUsage) -> Bool {
        a.authentication == b.authentication || a.authentication == .unknown || b.authentication == .unknown
    }
}

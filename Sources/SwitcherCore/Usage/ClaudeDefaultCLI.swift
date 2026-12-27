import Foundation

/// The default `claude` CLI is signed in as someone. When that someone is one of the saved Claude
/// accounts, the list shows one row for the account, not a second, nameless "CLI sign-in" row
/// repeating its numbers (`UsagePresentations.accounts`).
///
/// Nothing is linked on a guess. The CLI itself says who it is signed in as (`claude auth status`),
/// before and after its limits are read, and an account is that sign-in only when the organization
/// ID and the email both match both times. What the CLI said is compared in memory; a hash of it stays
/// there until the next read (`UsageSignInMark`), and nothing of it is kept anywhere else.
///
/// Only the list folds. The readings stay as they were read — the CLI's keeps its id, and a saved
/// account's own CLI profile is still read — so a pin, an alert or the menu bar choice that holds
/// on to a reading keeps holding on to it.
public enum ClaudeDefaultCLI {
    /// Who the default CLI says it is signed in as.
    public struct Login: Equatable, Sendable {
        public let orgID: String
        public let email: String

        public init(orgID: String, email: String) {
            self.orgID = orgID
            self.email = email
        }
    }

    /// A saved Claude account, as far as the comparison needs it.
    public struct Account: Equatable, Sendable {
        public let id: String
        public let orgUuid: String
        public let email: String?

        public init(id: String, orgUuid: String, email: String?) {
            self.id = id
            self.orgUuid = orgUuid
            self.email = email
        }
    }

    /// The saved account the CLI is signed in as: same organization ID and same email, the email
    /// compared without regard to case. nil when either is missing on either side, and when the
    /// answer fits more than one saved account — choosing between them would be a guess.
    public static func accountID(of login: Login?, among accounts: [Account]) -> String? {
        guard let login, !login.orgID.isEmpty, !login.email.isEmpty else { return nil }
        let matches = accounts.filter { account in
            guard let email = account.email, !email.isEmpty, account.orgUuid == login.orgID else { return false }
            return email.caseInsensitiveCompare(login.email) == .orderedSame
        }
        return matches.count == 1 ? matches[0].id : nil
    }

    /// The saved account the CLI was signed in as for the whole read. The CLI is asked before and
    /// after its limits are read, and both answers have to name the account: a sign-in that
    /// changed in between would put one account's limits on another account's row.
    public static func accountID(before: Login?, after: Login?, among accounts: [Account]) -> String? {
        guard let id = accountID(of: before, among: accounts),
              id == accountID(of: after, among: accounts) else { return nil }
        return id
    }

    /// The reading the account's one row shows. Its own CLI profile's when that read — the reading
    /// the row always showed. When the profile could not be read, or there is none, the default
    /// CLI's reading of the same account if that read. Numbers just read come before ones held through
    /// a failed read, whichever row has them; of two held ones, or two that are only last known, the later
    /// stand, so the row never goes back to older numbers. With none at all, the account's own again.
    public static func reading(own: AccountUsage?, cli: AccountUsage?) -> AccountUsage? {
        let both = [own, cli].compactMap { $0 }, read = both.filter { $0.state == .ok }
        return read.first { !$0.isHeld }
            ?? (read.isEmpty ? both.filter(\.showsLastKnown) : read).max { $0.readAt < $1.readAt }
            ?? own ?? cli
    }

    /// The default CLI's reading and the saved account's own, where both are of one sign-in.
    private static func readTwice(_ readings: [AccountUsage],
                                  savedAccountIDs: Set<String>) -> (own: AccountUsage, cli: AccountUsage)? {
        guard let cli = readings.first(where: { $0.provider == .claude && $0.accountRef == "cli" }),
              let account = cli.defaultCLIAccountID, savedAccountIDs.contains(account),
              let own = readings.first(where: { $0.id == "claude:app:\(account)" }) else { return nil }
        return (own, cli)
    }

    /// One sign-in read twice: the reading its account's row does not show, with the one it does. What is pinned
    /// or chosen on the first is the row's, and a limit is warned about once for both.
    public static func standIns(_ readings: [AccountUsage], savedAccountIDs: Set<String>) -> [String: String] {
        guard let (own, cli) = readTwice(readings, savedAccountIDs: savedAccountIDs) else { return [:] }
        return reading(own: own, cli: cli)?.id == cli.id ? [own.id: cli.id] : [cli.id: own.id]
    }

    /// The ids of the readings without a row that say nothing of their own either. The account's profile does
    /// while the row shows the CLI's: that it could not be read though the CLI just was, or that it is signed out.
    public static func unshown(_ readings: [AccountUsage], savedAccountIDs: Set<String>) -> Set<String> {
        guard let (own, cli) = readTwice(readings, savedAccountIDs: savedAccountIDs) else { return [] }
        guard reading(own: own, cli: cli)?.id == cli.id else { return [cli.id] }
        let isSameTrouble = (cli.isHeld || cli.state != .ok) && own.problem?.rule.holdsValue == true
        return own.isHeld || isSameTrouble ? [own.id] : []
    }

    /// The readings that are spoken about: `readings` without `unshown`, keeping their order.
    public static func shown(_ readings: [AccountUsage], savedAccountIDs: Set<String>) -> [AccountUsage] {
        let hidden = unshown(readings, savedAccountIDs: savedAccountIDs)
        guard !hidden.isEmpty else { return readings }
        return readings.filter { !hidden.contains($0.id) }
    }

    /// The reading that stands for the default `claude` CLI sign-in: when it is confirmed as a
    /// saved account, the reading that account's row shows (`reading(own:cli:)`); otherwise the
    /// default CLI's own reading, or `nil` when there is no default CLI reading.
    public static func defaultCLIReading(in readings: [AccountUsage],
                                         savedAccountIDs: Set<String>) -> AccountUsage? {
        guard let cli = readings.first(where: { $0.provider == .claude && $0.accountRef == "cli" }) else {
            return nil
        }
        guard let account = cli.defaultCLIAccountID, savedAccountIDs.contains(account) else {
            return cli
        }
        let own = readings.first { $0.id == "claude:app:\(account)" }
        return reading(own: own, cli: cli)
    }

    /// The folded default CLI reading that belongs to `usage`, when `usage` is a saved Claude
    /// account's own profile reading and the default CLI is currently confirmed (freshly read,
    /// `state == .ok`, same saved account) as that exact sign-in. Returns `nil` when unconfirmed,
    /// stale, failed, or belonging to another account.
    public static func foldedDefaultCLI(for usage: AccountUsage,
                                        in readings: [AccountUsage],
                                        savedAccountIDs: Set<String>,
                                        now: Date) -> AccountUsage? {
        guard usage.provider == .claude, usage.accountRef.hasPrefix("app:") else { return nil }
        let accountID = String(usage.accountRef.dropFirst("app:".count))
        guard savedAccountIDs.contains(accountID),
              let cli = readings.first(where: { $0.provider == .claude && $0.accountRef == "cli" }),
              cli.state == .ok, !cli.isHeld,
              cli.defaultCLIAccountID == accountID,
              cli.standsForNow(at: now),
              reading(own: usage, cli: cli)?.id == usage.id
        else { return nil }
        return cli
    }
}

import Foundation

/// The usage list as a value: the tools in their fixed order, each with its accounts, each account
/// with its name line, its limits and what it has to say. Which of these there is to show is
/// decided here, where tests hold it; a view draws what it is given, and anything else that shows
/// the same list — a terminal, an agent — says the same thing.
public struct UsageBoard: Equatable, Sendable {
    public struct Provider: Equatable, Identifiable, Sendable {
        public let provider: UsageProvider
        public let accounts: [UsageBoardAccount]
        /// Why some of its accounts show no limits and what to do about it: said once for the tool,
        /// not under every account it is true of.
        public let note: String?

        public var id: UsageProvider { provider }
    }

    /// Only tools that have an account, in `UsageProvider.allCases` order.
    public let providers: [Provider]

    /// `accounts` are the rows to list (`UsagePresentations.accounts`); `readings` are what the
    /// collectors returned, which tells a row still waiting for its first reading from one that
    /// has none. `compact` is the menu, which shows three limits an account; otherwise all of them.
    public init(accounts: [UsageAccountPresentation], readings: [AccountUsage], refreshing: Bool,
                boundClaudeAccountIDs: Set<String>, codexInstalled: Bool,
                enabledProviders: Set<UsageProvider>, showEmails: Bool, compact: Bool, now: Date) {
        providers = UsageProvider.allCases.compactMap { provider in
            let own = accounts.filter { $0.usage.provider == provider }
            guard !own.isEmpty else { return nil }
            let rows = own.map { account in
                UsageBoardAccount(
                    account, among: own.count,
                    awaiting: UsagePresentations.awaitsFirstRead(
                        account, readings: readings, refreshing: refreshing,
                        boundClaudeAccountIDs: boundClaudeAccountIDs, codexInstalled: codexInstalled),
                    boundClaudeAccountIDs: boundClaudeAccountIDs, enabledProviders: enabledProviders,
                    showEmails: showEmails, compact: compact, now: now)
            }
            return Provider(provider: provider, accounts: rows,
                            note: rows.contains(where: \.unlinked) ? L10n.t(.usageNotLinkedGroup) : nil)
        }
    }
}

/// One account of the list: its name line, its limits, and what stands under them.
public struct UsageBoardAccount: Equatable, Identifiable, Sendable {
    /// Limits under one caption. The menu gives a model's limits a line with the model's name; a
    /// limit of the whole plan, and every limit in the main window, has no caption.
    public struct LimitGroup: Equatable, Identifiable, Sendable {
        /// A captioned group has its first row's id: it is the same group when its numbers change.
        /// The main window's one group has a fixed id, so its rows keep theirs whichever comes first.
        public let id: String
        public let caption: String?
        public let rows: [UsageRow]
    }

    /// The last thing under an account's limits.
    public enum Closing: Equatable, Sendable {
        /// The tool is installed but its usage is not connected yet: offer to connect it, or to hide it.
        case connect
        /// Why there is no number, or that one is on its way. A failure is drawn as one.
        case note(String, failure: Bool)
    }

    public let usage: AccountUsage
    /// The name as the list shows it, under the current masking policy.
    public let name: String
    /// The sign-in's address on a line of its own; nil when the name already is the address, or
    /// there is none.
    public let email: String?
    public let plan: String?
    /// The one thing the row says about its sign-in, among its tool's accounts; nil when it is fine.
    public let standing: UsageAccountPresentation.Standing?
    public let standingLabel: String?
    /// Where to sign in again, for a row that has to.
    public let standingHelp: String?
    /// A saved Claude account with no CLI profile connected: nothing reads its limits.
    public let unlinked: Bool
    /// What VoiceOver adds on the row's way into Details, since the tool's note is outside the row.
    public let detailsHint: String?
    public let limits: [LimitGroup]
    /// How many limits the menu leaves to Details.
    public let moreLimits: Int
    public let resetCredits: UsageText.ResetCreditsLine?
    public let closing: Closing?
    /// The tool and the account, said before anything on the row.
    public let spokenName: String

    public var id: String { usage.id }

    init(_ account: UsageAccountPresentation, among count: Int, awaiting: Bool,
         boundClaudeAccountIDs: Set<String>, enabledProviders: Set<UsageProvider>,
         showEmails: Bool, compact: Bool, now: Date) {
        let usage = account.usage
        self.usage = usage
        name = Self.shownName(account.name, showEmails: showEmails)
        // The second identity line exists only for an address that is not already the name.
        email = account.email.flatMap { $0 == account.name ? nil : $0 }
            .map { showEmails ? $0 : Privacy.maskEmails(in: $0) }
        plan = UsageText.planTag(apiKey: usage.authentication == .apiKey, plan: usage.plan)
        spokenName = "\(UsageText.providerName(usage.provider)), \(name)"

        let standing = account.standing(among: count)
        self.standing = standing
        standingLabel = standing.map { account.standingLabel($0, language: L10n.language) }
        // A Codex account signs in again from its own tab, not Claude's.
        standingHelp = standing != .needsSignIn ? nil
            : usage.provider == .codex ? L10n.t(.usageLockRequiredHelpCodex)
            : L10n.t(.usageLockRequiredHelp, L10n.t(.uiRelogin))

        let unlinked = account.environment == .app
            && UsagePresentations.claudeAppUnlinked(usage: usage, boundAccountIDs: boundClaudeAccountIDs)
        self.unlinked = unlinked
        detailsHint = unlinked ? L10n.t(.usageNotLinkedGroup) : nil

        let shown = compact ? UsagePresentations.compactWindows(usage, now: now) : usage.windows
        limits = Self.groups(shown, among: usage.windows, captioned: compact)
        moreLimits = usage.windows.count - shown.count
        resetCredits = UsageText.resetCreditsLine(usage, now: now)
        closing = Self.closing(usage, awaiting: awaiting, unlinked: unlinked, enabledProviders: enabledProviders)
    }

    /// A name that is an address follows the address policy.
    public static func shownName(_ name: String, showEmails: Bool) -> String {
        !showEmails && name.contains("@") ? Privacy.maskEmails(in: name) : name
    }

    private static func groups(_ shown: [UsageWindow], among windows: [UsageWindow],
                               captioned: Bool) -> [LimitGroup] {
        guard captioned else {
            let rows = UsageRowIdentity.rows(shown, among: windows)
            return rows.isEmpty ? [] : [LimitGroup(id: "limits", caption: nil, rows: rows)]
        }
        return UsageText.menuGroups(shown, among: windows).map { group in
            let rows = UsageRowIdentity.rows(group.windows, among: windows)
            return LimitGroup(id: rows.first?.id ?? "", caption: group.caption, rows: rows)
        }
    }

    /// "Not linked" is the reason an unlinked account reports nothing, and its tool says it once:
    /// the row adds neither that nor the general "not reporting". Anything else it has to say stays.
    private static func closing(_ usage: AccountUsage, awaiting: Bool, unlinked: Bool,
                                enabledProviders: Set<UsageProvider>) -> Closing? {
        let failure: Bool
        if case .failed = usage.state { failure = true } else { failure = false }
        let reason = UsageText.reason(for: usage).map { Closing.note($0, failure: failure) }
        let refreshing = Closing.note(L10n.t(.usageRefreshing), failure: false)

        if usage.pinsAccountIdentity {
            if awaiting { return refreshing }
            return unlinked && usage.state == .notReporting ? nil : reason
        }
        if UsageCollection.canConnect(usage, enabledProviders: enabledProviders) { return .connect }
        return awaiting ? refreshing : reason
    }
}

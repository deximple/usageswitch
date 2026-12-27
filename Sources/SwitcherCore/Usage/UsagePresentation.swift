import Foundation

/// One usage row's identity-facing presentation: display name, environment, login
/// state, and which saved account (if any) owns it. Pure data — no Codable, no
/// SwiftUI, no new lookups in credentials or databases.
public struct UsageAccountPresentation: Equatable, Sendable {
    public enum Environment: String, Sendable { case cli, app }
    public enum Login: String, Sendable { case verified, saved, requiresSignIn, unknown }
    public enum Owner: Equatable, Sendable { case claude(String), codex(String) }

    public let usage: AccountUsage
    public var id: String { usage.id }
    public let name: String
    /// Memory only — the UI applies the current masking policy.
    public let email: String?
    public let environment: Environment?
    public let login: Login
    public let badgeActive: Bool
    public let owner: Owner?
    /// Where the account is signed in or open right now, confirmed by this read: the app, the
    /// CLI, or both. Empty exactly when `badgeActive` is false.
    public let currentEnvironments: [Environment]

    public init(usage: AccountUsage, name: String, email: String?, environment: Environment?,
                login: Login, badgeActive: Bool, owner: Owner?, currentEnvironments: [Environment]? = nil) {
        self.usage = usage; self.name = name; self.email = email
        self.environment = environment; self.login = login
        self.badgeActive = badgeActive; self.owner = owner
        // A row that only knows it is in use is in use in its own environment.
        self.currentEnvironments = currentEnvironments ?? (badgeActive ? [environment].compactMap { $0 } : [])
    }
}

extension UsageAccountPresentation {
    /// Whether this is the row of the reading `readingID`: the one it shows, or a saved Claude account's own CLI
    /// profile's while the row shows what the default CLI read.
    public func isRow(of readingID: String) -> Bool { readingID == id || readingID == stableID }

    /// The id that stays when the row changes which of its account's readings it shows: an open Details window
    /// follows the account by it.
    public var stableID: String {
        guard case .claude(let account) = owner else { return id }
        return "claude:app:\(account)"
    }
}

extension UsageProvider {
    /// How old this tool's reading may get and still stand for now. It belongs to the tool, not to the
    /// wait before the next read: a longer wait must not make old numbers current.
    public var currentReadingLimit: TimeInterval { UsagePresentations.verifiedAgeLimit }
}

extension AccountUsage {
    /// Whether the numbers are recent enough to stand for now. A read time in the future is not.
    public func standsForNow(at now: Date) -> Bool {
        (0...provider.currentReadingLimit).contains(now.timeIntervalSince(readAt))
    }
}

public enum UsagePresentations {
    /// How old a reading may get and still count as current: two reads and a little more.
    public static let verifiedAgeLimit: TimeInterval = 600

    /// When the list was read: every number it shows as current is at least this new. With none
    /// current, the latest read that left numbers or got an answer — or a round that failed throughout
    /// would say "updated 1m ago". Only then the latest row of any kind, so the line keeps its place.
    public static func listReadAt(_ usages: [AccountUsage], now: Date) -> Date? {
        if let oldest = usages.filter({ $0.state == .ok && $0.standsForNow(at: now) }).map(\.readAt).min() {
            return oldest
        }
        let answered = usages.filter { !$0.windows.isEmpty || $0.problem == nil }
        return (answered.isEmpty ? usages : answered).map(\.readAt).max()
    }

    /// Ordered identity presentations for the usage list. Each collected reading is
    /// preserved as-is; registered-but-uncollected environments append neutral rows.
    /// Names/emails come from the CURRENT registry, never stale collected labels.
    /// `claude`/`codex` are the live status models — nil in tests/demos means no
    /// registered metadata, so fixture rows stand alone.
    public static func accounts(
        readings: [AccountUsage],
        installations: [UsageInstallation],
        claude: SwitcherStatus?,
        codex: CodexStatus?,
        now: Date
    ) -> [UsageAccountPresentation] {
        var out: [UsageAccountPresentation] = []
        var codexSeen = Set<String>()
        var claudeAppIds = Set<String>()
        let savedClaudeIDs = Set((claude?.accounts ?? []).map(\.id))
        let codexAppInstalled = installations.contains { $0.provider == .codex && $0.app != nil }

        for usage in readings {
            let fresh = usage.state == .ok && usage.standsForNow(at: now)
            switch usage.provider {
            case .claude:
                guard !usage.id.hasPrefix("claude:app:") else { continue }
                // The default CLI said it is signed in as a saved account: that account has the
                // one row, and there is no second row for the CLI (`ClaudeDefaultCLI`).
                guard usage.defaultCLIAccountID.map(savedClaudeIDs.contains) != true else { continue }
                // Otherwise the CLI reading is separate from saved App logins — never linked on a guess.
                out.append(UsageAccountPresentation(
                    usage: usage, name: UsageText.accountLabel(usage, showEmails: true), email: nil,
                    environment: .cli,
                    login: fresh ? .verified : .unknown,
                    badgeActive: fresh, owner: nil))
            case .codex:
                // Owner matches the exact accountRef to a CodexAccount.id only —
                // never by label or email.
                // only REGISTERED accounts may own a reading — found/uncounted
                // candidates are unregistered environments, never owners
                let account = codex?.accounts.first { $0.id == usage.accountRef }
                if let account { codexSeen.insert(account.id) }
                let running = account?.pids.isEmpty == false
                let currentCLI = account?.kind == .standard || usage.accountRef == "standard"
                let login: UsageAccountPresentation.Login =
                    account?.state == .signedOut ? .requiresSignIn
                    : fresh && currentCLI ? .verified
                    : account?.identity != nil ? .saved
                    : fresh ? .verified : .unknown
                let signedInCLI = fresh && currentCLI && account?.state != .signedOut
                out.append(UsageAccountPresentation(
                    usage: usage,
                    name: account?.label ?? usage.label,
                    email: account?.email,
                    environment: running ? .app : currentCLI ? .cli : codexAppInstalled ? .app : .cli,
                    login: login,
                    badgeActive: running || signedInCLI,
                    owner: account.map { .codex($0.id) },
                    currentEnvironments: (running ? [.app] : []) + (signedInCLI ? [.cli] : [])))
            case .cursor, .grok, .gemini, .antigravity, .devin, .opencode, .copilot:
                let hasCLI = installations.contains { $0.provider == usage.provider && $0.cli != nil }
                let hasAntigravityApp = usage.provider == .antigravity
                    && installations.contains { $0.provider == usage.provider && $0.app != nil }
                let environment: UsageAccountPresentation.Environment? = hasCLI ? .cli
                    : hasAntigravityApp ? .app : nil
                out.append(UsageAccountPresentation(
                    usage: usage, name: UsageText.accountLabel(usage, showEmails: true), email: nil,
                    environment: environment, login: fresh ? .verified : .unknown,
                    badgeActive: fresh && hasCLI, owner: nil))
            }
        }

        // Registered Claude App accounts are included whenever the provider is
        // present — installed OR collected. Production registered accounts belong
        // even without an installation; the demo seam suppresses canned metadata.
        if installations.contains(where: { $0.provider == .claude })
            || readings.contains(where: { $0.provider == .claude })
            || !(claude?.accounts.isEmpty ?? true) {
            for account in claude?.accounts ?? [] {
                guard claudeAppIds.insert(account.id).inserted else { continue }
                let expired = account.sessionExpiresAt.map { $0 <= now } ?? false
                let login: UsageAccountPresentation.Login = switch account.snapshot {
                case .ready: expired ? .requiresSignIn : .saved
                case .expired, .corrupt: .requiresSignIn
                }
                let active = account.isActive
                    && claude?.claude.activeAccountUuid == account.accountUuid
                    && claude?.claude.activeOrgUuid == account.orgUuid
                    && account.snapshot == .ready && !expired
                // The default CLI's reading, when the CLI said it is signed in as this account. The
                // account still has one row: its own reading, or the CLI's (`ClaudeDefaultCLI.reading`).
                let cli = readings.first {
                    $0.provider == .claude && $0.accountRef == "cli" && $0.defaultCLIAccountID == account.id
                }
                let own = readings.first { $0.id == "claude:app:\(account.id)" }
                let row = ClaudeDefaultCLI.reading(own: own, cli: cli) ?? AccountUsage(
                    id: "claude:app:\(account.id)", provider: .claude,
                    accountRef: "app:\(account.id)", label: account.label,
                    plan: nil, windows: [], state: .notReporting,
                    readAt: now, toolVersion: nil)
                // The CLI said so when it was last asked, whether or not its limits came with it: the
                // numbers a row holds on to may be older than that. An aged answer no longer says it.
                let signedInCLI = cli.map {
                    (0...$0.provider.currentReadingLimit).contains(now.timeIntervalSince($0.namedAt))
                } ?? false
                out.append(UsageAccountPresentation(
                    usage: row, name: account.label, email: account.email,
                    environment: .app, login: login,
                    badgeActive: active || signedInCLI, owner: .claude(account.id),
                    currentEnvironments: (active ? [.app] : []) + (signedInCLI ? [.cli] : [])))
            }
        }

        // Registered Codex profiles that produced no reading: neutral nonnumeric rows.
        // A phantom empty standard home (no install, identity or registration) is excluded.
        let codexInstalled = installations.contains { $0.provider == .codex }
        for account in codex?.accounts ?? [] where !codexSeen.contains(account.id) {
            let phantom = account.kind == .standard && !codexInstalled
                && account.identity == nil
            guard !phantom else { continue }
            let running = account.pids.isEmpty == false
            let login: UsageAccountPresentation.Login =
                account.state == .signedOut ? .requiresSignIn
                : account.identity != nil ? .saved : .unknown
            let row = AccountUsage(
                id: "codex:\(account.id)", provider: .codex, accountRef: account.id,
                label: account.label, plan: account.identity?.plan, windows: [], state: .notReporting,
                readAt: now, toolVersion: nil,
                authentication: account.identity?.mode == .apiKey ? .apiKey : .unknown)
            out.append(UsageAccountPresentation(
                usage: row, name: account.label, email: account.email,
                environment: running ? .app : account.kind == .standard ? .cli : codexAppInstalled ? .app : .cli,
                login: login, badgeActive: running, owner: .codex(account.id)))
        }
        return UsageProvider.allCases.flatMap { provider in
            out.filter { $0.usage.provider == provider }
        }
    }

    /// How one window reads on the bars. `current` renders normally; `lastKnown` is the greyed
    /// "value as last read"; `resetSinceRead` drops the number because its reset has passed.
    public enum UsageWindowDisplay: Equatable, Sendable {
        case current
        case lastKnown
        case resetSinceRead
    }

    /// Display decision for one window: a reset-passed window never shows a number, a failed or
    /// over-age/invalid reading shows last-known, everything else is current.
    public static func windowDisplay(_ usage: AccountUsage, _ window: UsageWindow,
                                     now: Date) -> UsageWindowDisplay {
        if window.isStale(now: now) { return .resetSinceRead }
        if usage.state != .ok || !usage.standsForNow(at: now)
            || !(window.usedPercent.isFinite && (0...100).contains(window.usedPercent)) {
            return .lastKnown
        }
        return .current
    }

    /// Compact menu rows: at most 3. Common (scope-nil) windows keep original
    /// order; the most-constrained trustworthy fresh window leads, then the
    /// remaining common windows, then other trustworthy windows by used percent
    /// descending (original index breaks ties). Stale/invalid values never rank
    /// as current — if none are trustworthy the original order is returned and
    /// the existing dash rendering stands. Window data is never modified.
    public static func compactWindows(_ usage: AccountUsage, now: Date) -> [UsageWindow] {
        guard usage.state == .ok, usage.standsForNow(at: now)
        else { return Array(usage.windows.prefix(3)) }
        let valid = usage.windows.indices.filter {
            let window = usage.windows[$0]
            return window.usedPercent.isFinite && (0...100).contains(window.usedPercent)
                && !window.isStale(now: now)
        }
        let ranked = valid.sorted {
            let a = usage.windows[$0].usedPercent, b = usage.windows[$1].usedPercent
            return a != b ? a > b : $0 < $1
        }
        guard let first = ranked.first else { return Array(usage.windows.prefix(3)) }
        let common = valid.filter { $0 != first && usage.windows[$0].scope == nil }
        let scoped = ranked.filter { $0 != first && usage.windows[$0].scope != nil }
        return ([first] + common + scoped).prefix(3).map { usage.windows[$0] }
    }
}

extension UsagePresentations {
    /// The saved-App "not linked to CLI quota" note applies only while the saved
    /// account has no CLI profile binding — a bound row's windows are already that
    /// profile's reading. `usage.id` is `claude:<accountRef>`; `accountRef` is `app:<accountID>`.
    public static func claudeAppUnlinked(usage: AccountUsage, boundAccountIDs: Set<String>) -> Bool {
        // A reading the default CLI made for the account is that account's CLI quota.
        guard usage.defaultCLIAccountID == nil else { return false }
        guard usage.provider == .claude, usage.accountRef.hasPrefix("app:") else { return false }
        return !boundAccountIDs.contains(String(usage.accountRef.dropFirst("app:".count)))
    }
}

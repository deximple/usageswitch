import Foundation

/// Every user-visible string derived from a usage reading, in one place so the views stay dumb.
public enum UsageText {
    /// "Weekly", with a scope it becomes "Weekly · Fable".
    public static func name(of window: UsageWindow, scoped: Bool = true) -> String {
        let base: String
        switch window.kind {
        case .session: base = L10n.t(.usageWinSession)
        case .daily: base = L10n.t(.usageWinDaily)
        case .weekly: base = L10n.t(.usageWinWeekly)
        case .monthly: base = L10n.t(.usageWinMonthly)
        case .other: base = L10n.t(.usageWinOther)
        }
        guard scoped, let scope = window.scope else { return base }
        return L10n.t(.usageWinScope, base, scope)
    }

    /// The menu's short name for a window: its scope when that alone names it ("Fable"), else
    /// its kind. A scope shared with another window of the same account (Antigravity reports a
    /// weekly and a 5-hour window per model group) is the caption of their group (`menuGroups`),
    /// so each row under it is named by its kind alone: the name column can't hold both.
    public static func compactName(of window: UsageWindow, among windows: [UsageWindow]) -> String {
        guard let scope = window.scope, sharedScope(of: window, among: windows) == nil else {
            return name(of: window, scoped: false)
        }
        return scope
    }

    /// The menu's limit rows in order: windows that share a scope gather under that scope as a
    /// caption, placed where the first of them is shown; every other window stands alone.
    public static func menuGroups(_ shown: [UsageWindow], among windows: [UsageWindow]) -> [UsageMenuGroup] {
        shown.reduce(into: [UsageMenuGroup]()) { groups, window in
            guard let scope = sharedScope(of: window, among: windows) else {
                groups.append(UsageMenuGroup(caption: nil, windows: [window]))
                return
            }
            guard let index = groups.firstIndex(where: { $0.caption == scope }) else {
                groups.append(UsageMenuGroup(caption: scope, windows: [window]))
                return
            }
            groups[index] = UsageMenuGroup(caption: scope, windows: groups[index].windows + [window])
        }
    }

    /// The window's scope when another window of the account reports the same one.
    private static func sharedScope(of window: UsageWindow, among windows: [UsageWindow]) -> String? {
        guard let scope = window.scope, windows.contains(where: { $0 != window && $0.scope == scope })
        else { return nil }
        return scope
    }

    /// Remaining share 0…100 as an Int, or nil for non-finite or negative input. 104% used is
    /// still 0 left; a runaway value never overflows into a fake hundred.
    public static func percentLeft(_ usedPercent: Double) -> Int? {
        guard usedPercent.isFinite, usedPercent >= 0 else { return nil }
        return Int(max(0, min(100, 100 - usedPercent)).rounded())
    }

    /// Seconds until a reset, only when safely representable: non-finite or
    /// Int-overflowing intervals yield nil (views render a dash); past/sub-minute
    /// deltas yield 0 and mean "now".
    private static func safeSeconds(to resetsAt: Date, from now: Date) -> Int? {
        let delta = resetsAt.timeIntervalSince(now)
        guard delta.isFinite else { return nil }
        if delta < 60 { return 0 }
        if delta >= Double(Int.max) { return nil }
        let seconds = Int(delta)
        // representation bound: localized %d and callers assume day counts fit Int32
        if seconds / 86400 > Int(Int32.max) { return nil }
        return seconds
    }

    /// Compact locale-invariant countdown for the tight menu list: `2d 3h`, `1h 12m`, `5m`.
    /// Past/sub-minute reads mean the localized "now"; non-finite intervals yield a dash.
    public static func compactCountdown(to resetsAt: Date, from now: Date) -> String {
        guard let total = safeSeconds(to: resetsAt, from: now) else { return "—" }
        if total < 60 { return L10n.t(.usageNow) }
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let minutes = (total % 3600) / 60
        if days >= 1 { return hours > 0 ? "\(days)d \(hours)h" : "\(days)d" }
        if hours >= 1 { return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h" }
        return "\(minutes)m"
    }

    /// "58% left", rounded — "—" for a reading whose percent isn't a real number.
    public static func left(_ window: UsageWindow) -> String {
        percentLeft(window.usedPercent).map { $0 == 0 ? L10n.t(.usageUsedUp) : L10n.t(.usageLeft, $0) } ?? "—"
    }

    /// "2d 4h" / "1h 13m" / "5m"; a reset in the past or under a minute away is "now".
    public static func countdown(to resetsAt: Date, from now: Date) -> String {
        guard let seconds = safeSeconds(to: resetsAt, from: now) else { return "—" }
        let minutes = seconds / 60
        guard minutes >= 1 else { return L10n.t(.usageNow) }
        let days = minutes / 1440
        let hours = (minutes % 1440) / 60
        let mins = minutes % 60
        if days > 0 { return hours > 0 ? L10n.t(.usageDurDH, days, hours) : L10n.t(.usageDurD, days) }
        if hours > 0 { return mins > 0 ? L10n.t(.usageDurHM, hours, mins) : L10n.t(.usageDurH, hours) }
        return L10n.t(.usageDurM, minutes)
    }

    /// "Resets in 2h 5m", or "Resets within a minute" for the last minute — the countdown's "now"
    /// never lands inside the sentence. nil when the interval can't be counted.
    public static func resetsIn(_ resetsAt: Date, now: Date) -> String? {
        guard let seconds = safeSeconds(to: resetsAt, from: now) else { return nil }
        return seconds < 60 ? L10n.t(.usageResetsSoon) : L10n.t(.usageResetsIn, countdown(to: resetsAt, from: now))
    }

    /// "Limit resets: 2 · first expires in 29d 3h" — nil when the account holds none. The expiry part
    /// is left out when only the count is known.
    public static func resetCredits(_ credits: UsageResetCredits?, now: Date) -> String? {
        guard let credits, credits.available > 0 else { return nil }
        // Inside the last minute the countdown is "now", which doesn't fit the sentence: show the count alone.
        guard let expiry = credits.nextExpiry(now: now), expiry.timeIntervalSince(now) >= 60 else {
            return L10n.t(.usageResetCredits, credits.available)
        }
        return L10n.t(.usageResetCreditsExpiry, credits.available, countdown(to: expiry, from: now))
    }

    /// "updated 5m ago" for a stale window.
    public static func updatedAgo(readAt: Date, now: Date) -> String {
        let interval = max(60, now.timeIntervalSince(readAt))
        return L10n.t(.usageUpdatedAgo, countdown(to: Date(timeIntervalSince1970: interval),
                                                  from: Date(timeIntervalSince1970: 0)))
    }

    /// The row's reason. A saved Claude account whose CLI profile is signed out gets the
    /// profile-specific text — the generic one reads as "sign in to Claude Desktop".
    public static func reason(for usage: AccountUsage) -> String? {
        if usage.pinsAccountIdentity, usage.state == .unavailable(.noSignIn) {
            return L10n.t(.usageReasonClaudeProfileNoSignIn, L10n.t(.uiDetails))
        }
        return reason(usage.state, provider: usage.provider)
    }

    /// The reason to give at `now`: a row whose current numbers outlived a failed read has none until the
    /// numbers are too old, or at once when the user asked for that read (`AccountUsage.spokenState`).
    public static func reason(for usage: AccountUsage, now: Date) -> String? {
        let spoken = usage.spokenState(now: now)
        return spoken == usage.state ? reason(for: usage) : reason(spoken, provider: usage.provider)
    }

    /// "Updated 2:02 PM · last try 2:07 PM", and why that try failed while the row does not say it itself
    /// (`reason(for:now:)`). nil when the numbers are the last read's.
    public static func lastTry(_ usage: AccountUsage, now: Date, language: AppLanguage) -> String? {
        guard let attempt = usage.attempt else { return nil }
        let times = L10n.string(.usageLastTry, language: language,
                                [readTime(usage.readAt, now: now, language: language),
                                 readTime(attempt.at, now: now, language: language)])
        guard reason(for: usage, now: now) == nil,
              let why = reason(attempt.state, provider: usage.provider) else { return times }
        return times + " · " + why
    }

    /// The localized reason a non-ok reading isn't a number; nil for `.ok`.
    public static func reason(_ state: UsageState, provider: UsageProvider) -> String? {
        switch state {
        case .ok: return nil
        case .notReporting: return L10n.t(.usageReasonNotReporting)
        case .unavailable(let problem), .failed(let problem): return self.problem(problem, provider: provider)
        }
    }

    static func problem(_ problem: UsageProblem, provider: UsageProvider) -> String {
        switch problem {
        case .noSignIn: return L10n.t(.usageReasonNoSignIn, providerName(provider))
        case .signInExpired: return L10n.t(.usageReasonSignInExpired, cliCommand(provider))
        case .cliMissing: return L10n.t(.usageReasonCliMissing)
        case .cliFailedToStart: return L10n.t(.usageReasonCliFailedToStart)
        case .managed: return L10n.t(.usageReasonManaged)
        case .refused: return L10n.t(.usageReasonRefused)
        case .signInRejected: return L10n.t(.usageReasonSignInRejected, cliCommand(provider))
        case .timeout: return L10n.t(.usageReasonTimeout)
        case .network: return L10n.t(.usageReasonNetwork)
        case .serverError: return L10n.t(.usageReasonServerError)
        case .credentialUnreadable: return L10n.t(.usageReasonCredentialUnreadable, providerName(provider))
        case .schemaChanged: return L10n.t(.usageReasonSchemaChanged, providerName(provider))
        case .rateLimited: return L10n.t(.usageReasonRateLimited)
        case .connectionRequired: return L10n.t(.usageReasonConnectionRequired)
        case .notEligible:
            return provider == .gemini ? L10n.t(.usageReasonGeminiRetired)
                : L10n.t(.usageReasonNotEligible, providerName(provider))
        case .accountMismatch: return L10n.t(.usageReasonAccountMismatch)
        case .profileInvalid: return L10n.t(.usageReasonProfileInvalid)
        }
    }

    /// The vendor CLI the user runs once to refresh a local sign-in — display only.
    public static func cliCommand(_ provider: UsageProvider) -> String {
        switch provider {
        case .claude: return "claude auth login"
        case .codex: return "codex login"
        case .cursor: return "cursor-agent login"
        case .grok: return "grok login"
        case .gemini: return "gemini"
        case .antigravity: return "agy"
        case .devin: return "devin auth login"
        case .opencode: return "opencode auth login"
        case .copilot: return "gh auth login"
        }
    }

    public static func providerName(_ provider: UsageProvider) -> String {
        switch provider {
        case .claude: return "Claude"
        case .codex: return "Codex"
        // Cursor became Grok Build on 30 November 2026. Its sign-in, CLI and dashboard still carry
        // Cursor's name, and xAI's `grok` CLI (the Grok row) calls itself Grok Build too.
        case .cursor: return "Grok Build (Cursor)"
        case .grok: return "Grok"
        case .gemini: return "Gemini"
        case .antigravity: return "Antigravity"
        case .devin: return "Devin"
        case .opencode: return "OpenCode"
        case .copilot: return "GitHub Copilot"
        }
    }

    /// The name where a line cannot hold the whole one: the part in parentheses gives way.
    public static func providerShortName(_ provider: UsageProvider) -> String {
        switch provider {
        case .cursor: return "Grok Build"
        default: return providerName(provider)
        }
    }

    /// SF Symbol name per provider.
    public static func providerGlyph(_ provider: UsageProvider) -> String {
        switch provider {
        case .claude: return "asterisk"
        case .codex: return "hexagon"
        case .cursor: return "cube"
        case .grok: return "star"
        case .gemini: return "sparkle"
        case .antigravity: return "sparkles"
        case .devin: return "diamond"
        case .opencode: return "circle"
        case .copilot: return "paperplane"
        }
    }

    /// The bundle name of the provider's desktop app, whose icon stands beside the provider's name.
    /// It names where the icon is read from and nothing else: a provider counts as installed by the
    /// rules in `UsageInstallations`, which this does not change.
    public static func providerAppName(_ provider: UsageProvider) -> String {
        switch provider {
        case .claude: return "Claude.app"
        case .codex: return "Codex.app"
        case .cursor: return "Cursor.app"
        case .grok: return "Grok.app"
        case .gemini: return "Gemini.app"
        case .antigravity: return "Antigravity.app"
        case .devin: return "Devin.app"
        case .opencode: return "OpenCode.app"
        case .copilot: return "GitHub Copilot.app"
        }
    }

    /// The account line: fixed names for the CLI and Cursor rows (no identity), emails masked
    /// unless the user chose to always show them.
    public static func accountLabel(_ usage: AccountUsage, showEmails: Bool) -> String {
        switch (usage.provider, usage.accountRef) {
        case (.claude, "cli"): return L10n.t(.usageLabelCLI)
        case (.cursor, _): return L10n.t(.usageLabelCursor)
        default: return showEmails ? usage.label : Privacy.maskEmails(in: usage.label)
        }
    }

    /// When a figure was read, as a clock time in the app's language. The date is added once the
    /// reading is not from today, so an older figure never looks like today's.
    public static func readTime(_ date: Date, now: Date, language: AppLanguage,
                                calendar: Calendar = .current) -> String {
        let style = Date.FormatStyle(
            date: calendar.isDate(date, inSameDayAs: now) ? .omitted : .abbreviated,
            time: .shortened,
            locale: Locale(identifier: language.rawValue),
            calendar: calendar,
            timeZone: calendar.timeZone)
        return date.formatted(style)
    }

    /// The word beside an account's name, wherever the account is listed: "API" for an API-key
    /// profile (billed per use, no plan), else the plan's name, else nothing — a plan is never
    /// made up, and "subscription" is not a plan.
    public static func planTag(apiKey: Bool, plan: String?) -> String? {
        apiKey ? "API" : planName(plan)
    }

    /// Plan badge text: known plans get their display name, anything else shows as reported.
    public static func planName(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        switch raw.lowercased() {
        case "plus": return "Plus"
        case "pro": return "Pro"
        case "prolite": return "Pro Lite"
        case "team": return "Team"
        case "business": return "Business"
        case "enterprise": return "Enterprise"
        case "free": return "Free"
        default: return raw
        }
    }
}

/// One caption and the limit rows under it in the menu; a window that stands alone has no caption.
public struct UsageMenuGroup: Hashable, Sendable {
    public let caption: String?
    public let windows: [UsageWindow]

    public init(caption: String?, windows: [UsageWindow]) {
        self.caption = caption
        self.windows = windows
    }
}

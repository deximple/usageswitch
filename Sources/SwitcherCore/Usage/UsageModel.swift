import Foundation

/// Where a usage reading came from.
public enum UsageProvider: String, Codable, Sendable, CaseIterable {
    case claude, codex, cursor, grok, gemini, antigravity, devin, opencode, copilot

    /// Claude and Codex are read through their own vendor CLIs; every other provider
    /// touches local credentials or network and requires an explicit consent grant.
    public var requiresConsent: Bool { self != .claude && self != .codex }

    /// Stored next to the provider in `usageConnections` when its connect dialog was re-described.
    /// A grant without it was given under the older wording and no longer counts.
    public var disclosureMarker: String? {
        switch self {
        case .cursor: "cursor.v2"
        case .grok: "grok.v2"
        case .antigravity: "antigravity.v3"
        case .gemini: "gemini.v2"
        case .opencode: "opencode.v2"
        default: nil
        }
    }

    /// The connect dialog's explanation: what is read, what is run, and where requests go.
    public var consentBodyKey: L10nKey? {
        switch self {
        case .claude, .codex: nil
        case .cursor: .usageCursorAlertBody
        case .grok: .uiConnectGrokBody
        case .gemini: .uiConnectGeminiBody
        case .antigravity: .uiConnectAntigravityBody
        case .devin: .uiConnectDevinBody
        case .opencode: .uiConnectOpenCodeBody
        // Reachable only once gh detection lands — consent wording exists ahead of it.
        case .copilot: .uiConnectCopilotBody
        }
    }
}

public extension SwitcherSettings {
    /// Effective consent set: known consent-required providers present in
    /// `usageConnections`, plus Cursor when its legacy flag is on. Unknown values
    /// in `usageConnections` are ignored, never granted. A provider with a `disclosureMarker`
    /// is granted only together with that marker.
    var enabledUsageProviders: Set<UsageProvider> {
        // cursorUsageEnabled is Cursor's only switch — a "cursor" entry in usageConnections
        // never grants it (nor any non-consent provider); only its marker is read from there.
        let stored = usageConnections ?? []
        func hasMarker(_ provider: UsageProvider) -> Bool {
            provider.disclosureMarker.map(stored.contains) ?? true
        }
        var out = Set(stored.compactMap { UsageProvider(rawValue: $0) }
            .filter { $0.requiresConsent && $0 != .cursor }
            .filter(hasMarker))
        if cursorUsageEnabled == true, hasMarker(.cursor) { out.insert(.cursor) }
        return out
    }

    /// Providers whose rows stay out of the usage list: turned off in ⚙︎ › Usage Connections
    /// and not turned on since. Unknown or consent-free entries hide nothing.
    var hiddenUsageProviders: Set<UsageProvider> {
        Set((turnedOffUsageConnections ?? []).compactMap { UsageProvider(rawValue: $0) }
            .filter(\.requiresConsent))
            .subtracting(enabledUsageProviders)
    }
}

/// How the account authenticates to the provider. Subscription and API-key accounts are billed
/// differently, so they must never be conflated; `unknown` means the channel didn't say.
public enum UsageAuthentication: String, Codable, Sendable {
    case subscription, apiKey, unknown
}

/// One reported usage window (a session, a week, a billing month, …).
public struct UsageWindow: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case session, daily, weekly, monthly, other }

    /// Classified from `durationMinutes`, never from which slot a channel reported it in.
    public let kind: Kind
    /// A window inside the plan ("Fable", "Cursor Models", "Other Models"); nil means the whole plan.
    public let scope: String?
    public let durationMinutes: Int?
    /// 0…100.
    public let usedPercent: Double
    public let resetsAt: Date?

    public init(scope: String? = nil, durationMinutes: Int?, usedPercent: Double, resetsAt: Date?) {
        self.kind = Self.kind(durationMinutes: durationMinutes)
        self.scope = scope
        self.durationMinutes = durationMinutes
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
    }

    public static func kind(durationMinutes: Int?) -> Kind {
        guard let minutes = durationMinutes else { return .other }
        switch minutes {
        case 1...300: return .session
        case 1440: return .daily
        case 10080: return .weekly
        case 40320...44640: return .monthly
        default: return .other
        }
    }

    /// The reset moment has passed, so the number no longer says where the window stands.
    public func isStale(now: Date) -> Bool {
        resetsAt.map { $0 <= now } ?? false
    }

    /// A number read at `readAt` still says something at `now`: until its reset, or — when the
    /// reset is unknown — for one window length. Unknown reset and length: never.
    public func isMeaningfulAsLastKnown(readAt: Date, now: Date) -> Bool {
        if let resetsAt { return resetsAt > now }
        guard let durationMinutes, durationMinutes > 0 else { return false }
        return now.timeIntervalSince(readAt) < TimeInterval(durationMinutes) * 60
    }
}

/// Why a reading isn't a number. These are the only reasons a user ever sees: channel messages
/// can carry account identity, so their text is never surfaced.
public enum UsageProblem: String, Codable, Sendable, CaseIterable {
    case noSignIn, cliMissing, managed, refused, timeout, network, schemaChanged, rateLimited
    /// The vendor CLI is there but couldn't be started — not the same as a missing one.
    case cliFailedToStart
    /// The provider rejected the stored sign-in (HTTP 401/403): it was revoked, replaced by
    /// another sign-in, or belongs to an account the endpoint won't serve. The vendor CLI's
    /// own login fixes it.
    case signInRejected
    /// The service answered that something is wrong on its side — not the same as no answer.
    case serverError
    /// The stored sign-in is there, or may be, and could not be read: the Keychain was locked, its
    /// dialog was denied or not answered, or the tool's own file did not open or was half written.
    case credentialUnreadable
    case profileInvalid
    /// Installed but not connected (Cursor usage off). Created by orchestration, never by a collector.
    case connectionRequired
    /// A stored credential parsed fine but is expired or too close to expiry, and no consented
    /// memory-only refresh (Gemini) could replace it. The vendor CLI refreshes its own sign-in.
    case signInExpired
    /// The vendor says this account can't use the feature (e.g. a retired plan).
    case notEligible
    /// The answer named another account than the one this row reads (a login changed mid-read).
    case accountMismatch
}

public enum UsageState: Equatable, Sendable {
    case ok, notReporting, unavailable(UsageProblem), failed(UsageProblem)
}

/// A failed read that came after the one a row's numbers are from.
public struct UsageAttempt: Equatable, Sendable {
    public let at: Date
    public let state: UsageState
    /// The user asked for this read, or for an earlier one that has failed since the numbers were read.
    public let asked: Bool
    /// The read could still say whose it was: only its limits are missing.
    public let named: Bool
}

/// One account's usage as last read. Readings are never persisted. A reading made from another one is a
/// copy with only what differs changed, so that nothing the other one carried is dropped on the way.
public struct AccountUsage: Equatable, Identifiable, Sendable {
    /// "<provider>:<accountRef>"
    public internal(set) var id: String
    public internal(set) var provider: UsageProvider
    /// Codex account id; "cli" for Claude; "cursor" for Cursor.
    public internal(set) var accountRef: String
    /// Shown name (masked per settings by the caller).
    public internal(set) var label: String
    public internal(set) var plan: String?
    public internal(set) var windows: [UsageWindow]
    public internal(set) var state: UsageState
    public internal(set) var readAt: Date
    /// CLI/app version stamp, for diagnosing a schema change after a vendor update.
    public internal(set) var toolVersion: String?
    /// How this account authenticates; drives label/badge wording and billing separation.
    public internal(set) var authentication: UsageAuthentication
    /// Memory-only opaque hash tying a reading to a login — distinguishes two accounts that share a
    /// display name without persisting a personal identifier. Never written to the snapshot JSON.
    public internal(set) var identityKey: String?
    /// Limit resets the vendor granted this account (Codex today); nil when the vendor reports none.
    public internal(set) var resetCredits: UsageResetCredits?
    /// The saved Claude account the default `claude` CLI said it is signed in as. Only the default
    /// CLI's own reading carries it (`ClaudeUsageCollector.collect(among:)`); nil when the CLI is
    /// none of the saved accounts, or could not say. Memory only: it is not in the snapshot.
    public internal(set) var defaultCLIAccountID: String?
    /// What the read signed in with, as a hash (`UsageSignInMark`), on every row of a tool that has one —
    /// a failed read's too. nil when no sign-in was seen. Memory only, like `identityKey`.
    public internal(set) var signInMark: String?
    /// The failed read that came after the numbers this row shows. nil when the numbers are the last
    /// read's — and on a row without numbers, whose own state is that read's. Memory only.
    public internal(set) var attempt: UsageAttempt?

    public init(id: String, provider: UsageProvider, accountRef: String, label: String, plan: String?,
                windows: [UsageWindow], state: UsageState, readAt: Date, toolVersion: String?,
                authentication: UsageAuthentication = .unknown, identityKey: String? = nil,
                resetCredits: UsageResetCredits? = nil, defaultCLIAccountID: String? = nil) {
        self.id = id; self.provider = provider; self.accountRef = accountRef; self.label = label
        self.plan = plan; self.windows = windows; self.state = state; self.readAt = readAt
        self.toolVersion = toolVersion
        self.authentication = authentication; self.identityKey = identityKey
        self.resetCredits = resetCredits
        self.defaultCLIAccountID = defaultCLIAccountID
    }

    /// The same reading, saying which saved account the default CLI is signed in as.
    public func confirmedDefaultCLI(of accountID: String) -> AccountUsage {
        var row = self
        row.defaultCLIAccountID = accountID
        return row
    }

    /// The id names one saved Claude account (`claude:app:<accountUuid>__<orgUuid>`), so a previous
    /// reading under the same id can only be that account's.
    public var pinsAccountIdentity: Bool { provider == .claude && accountRef.hasPrefix("app:") }

    /// What ties the reading to a sign-in: its own fingerprint, else the saved Claude account the row
    /// is for. nil when nothing does. Compared in memory only, like `identityKey`.
    public var loginKey: String? {
        if let identityKey, !identityKey.isEmpty { return "login:" + identityKey }
        return pinsAccountIdentity ? Self.loginKey(savedClaude: String(accountRef.dropFirst("app:".count))) : nil
    }

    /// The key of a saved Claude account, for a reading another row made of it.
    public static func loginKey(savedClaude accountID: String) -> String { "account:" + accountID }

    /// The sign-in the numbers are of: `loginKey`, else the saved account the default CLI named around the
    /// read. Not for the pace, which one failed `claude auth status` would then start over.
    var historyLogin: String? { loginKey ?? defaultCLIAccountID.map(Self.loginKey(savedClaude:)) }

    /// The numbers are still current, and a later read failed.
    public var isHeld: Bool { state == .ok && attempt != nil }

    /// When a read last said whose row this is: it can do that and still come back without limits.
    public var namedAt: Date { attempt.flatMap { $0.named ? $0.at : nil } ?? readAt }

    /// The state to speak about: the failed read's once the numbers are no longer current, and at once
    /// when the user asked for that read.
    public func spokenState(now: Date) -> UsageState {
        guard state == .ok, let attempt else { return state }
        return attempt.asked || !standsForNow(at: now) ? attempt.state : .ok
    }

    /// A failed/unavailable row that still carries windows: they are the last successful read's.
    public var showsLastKnown: Bool { state != .ok && state != .notReporting && !windows.isEmpty }

    /// The problem out of `.failed`/`.unavailable`, nil for the other states.
    public var problem: UsageProblem? {
        switch state {
        case .unavailable(let problem), .failed(let problem): return problem
        default: return nil
        }
    }

    /// Keeps the previous reading's windows on a failed/unavailable re-read — but only when the
    /// new reading is provably the same login. Returns `self` unless:
    ///   - the read failed for a reason that says nothing against the old numbers
    ///     (`UsageProblem.Rule.keepsLastValue`; never `.ok` or `.notReporting`),
    ///   - the row pins account identity (`claude:app:*`) or is a subscription account with
    ///     a non-empty identity key,
    ///   - a previous reading exists with the same id (and, for subscription rows, the same
    ///     authentication and identity key), and it has windows that haven't reset at `now`.
    /// Fail-closed by design: a new login, an API-mode switch, an unknown-identity row
    /// (`claude:cli`/Cursor) or a broken profile binding (.accountMismatch/.profileInvalid)
    /// can never show numbers that belong to a different login.
    public func retainingWindows(from previous: AccountUsage?, now: Date) -> AccountUsage {
        guard problem?.rule.keepsLastValue == true,
              let previous, previous.id == id, !previous.windows.isEmpty else { return self }
        let sameLogin = pinsAccountIdentity
            || (authentication == .subscription && identityKey?.isEmpty == false
                && previous.authentication == authentication && previous.identityKey == identityKey)
        guard sameLogin else { return self }
        let kept = previous.windows.filter { $0.isMeaningfulAsLastKnown(readAt: previous.readAt, now: now) }
        guard !kept.isEmpty else { return self }
        var row = self
        row.windows = kept
        row.readAt = previous.readAt
        row.plan = plan ?? previous.plan
        row.resetCredits = resetCredits ?? previous.resetCredits
        return row
    }
}

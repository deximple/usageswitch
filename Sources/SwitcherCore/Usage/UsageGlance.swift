import Foundation

/// The menu's list: what a glance needs and nothing more. It is made from the full list
/// (`UsageBoard`). An account's line is a mark, a name and — only when there is something to act
/// on — one word; under it are its limits as rows. Accounts with nothing to show fold into one
/// line, and a tool with a single account has no account line at all. The address, the plan and
/// reset tickets belong to the screens one goes into to read.
public struct UsageGlance: Equatable, Sendable {
    /// The one thing a heading says at its end.
    public struct Word: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// A limit under this heading is on course to run out before it resets.
            case verdict(UsageVerdict)
            /// The saved sign-in has to be renewed.
            case needsSignIn
            /// Billed by API key: there are no limits to read.
            case apiBilling
            /// No CLI profile is connected, so nothing reads the account's limits.
            case notLinked
        }

        public let kind: Kind
        public let text: String
        /// Written bold: something to do, or a verdict as near as a bold reset.
        public let stressed: Bool

        public init(kind: Kind, text: String, stressed: Bool) {
            self.kind = kind
            self.text = text
            self.stressed = stressed
        }
    }

    /// What stands in the place before an account's name.
    public enum Mark: Equatable, Sendable {
        /// Signed in or open right now: the dot the legend names.
        case inUse
        /// Something to do on this account.
        case attention
    }

    public struct Limit: Equatable, Identifiable, Sendable {
        /// Stays with the limit from one reading to the next (`UsageRowIdentity`).
        public let id: String
        public let window: UsageWindow
        public let row: UsageBoardRow
    }

    /// Limits under one caption: a model's, under the model's name. Limits of the whole plan have none.
    public struct LimitGroup: Equatable, Identifiable, Sendable {
        public let id: String
        public let caption: String?
        /// The earliest verdict under this caption.
        public let word: Word?
        public let limits: [Limit]
    }

    public struct Account: Equatable, Identifiable, Sendable {
        public let usage: AccountUsage
        public let name: String
        public let mark: Mark?
        /// Drawn at the end of the account's line, or of the tool's line when the account has none.
        public let word: Word?
        /// Where to go about the word, for a sign-in to renew.
        public let wordHelp: String?
        public let groups: [LimitGroup]
        /// How many limits are left to Details.
        public let moreLimits: Int
        public let closing: UsageBoardAccount.Closing?
        /// The tool and the account: what VoiceOver says before anything under the line.
        public let spokenName: String
        /// The whole line in words: the tool, the account, where it is in use, and its word.
        public let spokenLine: String

        public var id: String { usage.id }
    }

    public struct Provider: Equatable, Identifiable, Sendable {
        public let provider: UsageProvider
        public let accounts: [Account]
        /// Saved accounts with no CLI profile connected, counted on one line.
        public let foldedUnlinked: Int
        /// A tool with one account has no account line: its limits stand under the tool's own line,
        /// which carries that account's word.
        public let showsAccountLines: Bool

        public var id: UsageProvider { provider }
    }

    public let providers: [Provider]
    /// The legend names the in-use dot only when a dot is on screen.
    public let showsInUseLegend: Bool

    /// `held` is the level each bar showed at the last reading (`UsageBarMemory.previous`).
    public init(_ board: UsageBoard, pace: [String: UsagePace.Reading], pins: Set<String>,
                held: (AccountUsage, UsageWindow) -> UsageBarPalette.Role?, warnAt: Double,
                emphasis: ResetEmphasisSettings = .standard, now: Date) {
        providers = board.providers.map { tool in
            // Nothing to show, nothing to say and nothing to do: not connected, not in use, sign-in
            // fine, no limits and no reason of its own. A line is not spent on hiding one line, so a
            // single such account stays.
            let foldable = tool.accounts.filter {
                $0.unlinked && $0.standing == nil && $0.closing == nil && $0.usage.windows.isEmpty
            }
            let folded = foldable.count > 1 ? Set(foldable.map(\.id)) : []
            let headed = tool.accounts.count > 1
            let lines = tool.accounts.filter { !folded.contains($0.id) }.map { account in
                let rows = account.usage.windows.map { window in
                    let key = UsagePriority.key(account.usage, window)
                    return UsageBoardRow(usage: account.usage, window: window, now: now, compact: true,
                                         pace: pace[key], held: held(account.usage, window),
                                         pinned: pins.contains(key), warnAt: warnAt, emphasis: emphasis)
                }
                return Account(account, rows: rows, now: now)
            }
            return Provider(provider: tool.provider, accounts: lines, foldedUnlinked: folded.count,
                            showsAccountLines: headed)
        }
        showsInUseLegend = Self.showsInUseLegend(for: board)
    }

    /// Whether the list made from `board` has an in-use dot on screen. A tool's only account has
    /// none — there is nothing to tell it from — and an account in use is never folded away.
    public static func showsInUseLegend(for board: UsageBoard) -> Bool {
        board.providers.contains { tool in
            tool.accounts.count > 1 && tool.accounts.contains { $0.standing == .inUse }
        }
    }
}

extension UsageGlance.Account {
    /// `rows` are the account's limits, one for each of its windows in order.
    init(_ account: UsageBoardAccount, rows: [UsageBoardRow], now: Date) {
        let usage = account.usage
        self.usage = usage
        name = account.name
        spokenName = account.spokenName

        switch account.standing {
        case .inUse: mark = .inUse
        case .needsSignIn: mark = .attention
        case nil: mark = nil
        }

        // What there is to do comes before what there is to know.
        let state: UsageGlance.Word?
        if account.standing == .needsSignIn {
            state = UsageGlance.Word(kind: .needsSignIn, text: L10n.t(.usageLockRequired), stressed: true)
        } else if account.unlinked {
            state = UsageGlance.Word(kind: .notLinked, text: L10n.t(.usageNotLinkedWord), stressed: false)
        } else if usage.authentication == .apiKey, usage.windows.isEmpty {
            state = UsageGlance.Word(kind: .apiBilling, text: L10n.t(.usageAPIBilled), stressed: false)
        } else {
            state = nil
        }
        // What to do about the word, where the pointer or VoiceOver asks: where to sign in again,
        // or — the tool's one note about connecting a profile is not drawn in the menu — where to connect.
        switch state?.kind {
        case .needsSignIn: wordHelp = account.standingHelp
        case .notLinked: wordHelp = L10n.t(.usageNotLinkedGroup)
        default: wordHelp = nil
        }

        let limits = Self.shown(zip(account.limits, rows).map { UsageGlance.Limit(id: $0.id, window: $0.window, row: $1) },
                                windows: usage.windows, usage: usage, now: now)
        moreLimits = usage.windows.count - limits.count
        // Each window of a group takes the first limit not yet placed that holds it, so two limits
        // equal in every field stay two rows, each with its own id.
        let grouped = UsageText.menuGroups(limits.map(\.window), among: usage.windows)
            .reduce(into: (groups: [(caption: String?, limits: [UsageGlance.Limit])](), rest: limits)) { result, group in
                let placed = group.windows.compactMap { window -> UsageGlance.Limit? in
                    result.rest.firstIndex { $0.window == window }.map { result.rest.remove(at: $0) }
                }
                result.groups.append((caption: group.caption, limits: placed))
            }.groups

        // The verdict stands on the nearest heading over its limit. Under a model's caption that is
        // the caption: the row there is named by its kind alone, so on the account's line "Weekly"
        // would not say which model's. A limit of the whole plan has the account's line — or, for a
        // tool with one account, the tool's line, where this account's word is drawn.
        func verdictWord(_ limits: [UsageGlance.Limit]) -> UsageGlance.Word? {
            guard let earliest = UsageVerdict.earliest(limits.compactMap(\.row.verdict)),
                  let limit = limits.first(where: { $0.row.key == earliest.windowKey }) else { return nil }
            // A forecast under a minute away is still "about a minute", never "now".
            let moment = max(earliest.at, now.addingTimeInterval(60))
            return UsageGlance.Word(
                kind: .verdict(earliest),
                text: L10n.t(.usageVerdictShort, limit.row.label, UsageText.forecastCountdown(to: moment, from: now)),
                stressed: earliest.stressed)
        }
        groups = grouped.map { group in
            // A caption's group is the same group whichever of its limits comes first; a limit
            // without a caption is a group of its own.
            UsageGlance.LimitGroup(id: group.caption.map { "caption/\($0)" } ?? group.limits.first?.id ?? "",
                                   caption: group.caption,
                                   word: group.caption == nil ? nil : verdictWord(group.limits),
                                   limits: group.limits)
        }
        let word = state ?? verdictWord(grouped.filter { $0.caption == nil }.flatMap(\.limits))
        self.word = word

        // The word already says why there is nothing to read: "not reporting" is not added to it.
        if case .note = account.closing, usage.state == .notReporting, state != nil {
            closing = nil
        } else {
            closing = account.closing
        }

        // A sign-in to renew is the word itself; anything else says where the account is in use.
        let standing = account.standing == .needsSignIn ? nil : account.standingLabel
        spokenLine = [account.spokenName, standing, word?.text].compactMap { $0 }.joined(separator: ", ")
    }

    /// Three limits by the app's own choice (`UsagePresentations.compactWindows`), and with them
    /// any pinned limit and any limit with a verdict: those are never folded away. A line is not
    /// spent on hiding one limit: when only one would be left out, all are shown.
    ///
    /// They stand in one order whatever order the tool reports them in, so the same limit is in
    /// the same place down the list: the whole plan's limits first, then each model's, and within
    /// each the shorter limit before the longer.
    private static func shown(_ limits: [UsageGlance.Limit], windows: [UsageWindow], usage: AccountUsage,
                              now: Date) -> [UsageGlance.Limit] {
        let chosen = Set(UsageRowIdentity.rows(UsagePresentations.compactWindows(usage, now: now),
                                               among: windows).map(\.id))
        let kept = limits.filter { chosen.contains($0.id) || $0.row.pinned || $0.row.verdict != nil }
        let shown = limits.count - kept.count == 1 ? limits : kept

        let scopes = shown.compactMap(\.window.scope)
        func place(_ limit: UsageGlance.Limit) -> (Int, Int) {
            (limit.window.scope.flatMap(scopes.firstIndex).map { $0 + 1 } ?? 0,
             limit.window.durationMinutes ?? .max)
        }
        return shown.enumerated().sorted { first, second in
            let a = place(first.element), b = place(second.element)
            return a != b ? a < b : first.offset < second.offset
        }.map(\.element)
    }
}

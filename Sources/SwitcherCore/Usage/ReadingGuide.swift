import Foundation

/// "How to read the list": the guide shown once, the first time the menu is opened. It points,
/// step by step, at a sample list — on a first open the user's own list may have nothing to point
/// at, and it may not hold the states worth explaining. What each step lights and the sample
/// itself are values here; a view draws them.
public enum ReadingGuide {
    /// One thing a step.
    public enum Step: Int, CaseIterable, Sendable {
        /// One row is one limit: its name, what is left, the time to its reset.
        case row
        /// The colour and the mark change together as what is left shrinks.
        case color
        /// The nearer the reset, the stronger its time is written.
        case resetTime
        /// The dot is the account in use; the word at the line's end is something to do.
        case accountLine
        /// What each tab is for, and where to see this again.
        case tabs

        /// "2 / 5".
        public var number: Int { rawValue + 1 }
        public var next: Step? { Step(rawValue: rawValue + 1) }
        public var previous: Step? { Step(rawValue: rawValue - 1) }
        public var isLast: Bool { next == nil }
    }

    /// Something a step lights. Always a whole row or line — never a column, which would cut the
    /// word at a line's end.
    public enum Spot: Hashable, Sendable {
        case accountLine(String)
        case limit(account: String, key: String)
        case tabs
    }

    /// The sample list and the accounts in it the steps point at.
    public struct Sample: Equatable, Sendable {
        public let glance: UsageGlance
        /// An account with nothing remarkable: its first row is the ordinary row.
        let ordinary: String
        /// An account in use with a limit running low and a verdict on its line.
        let busy: String
        /// An account with a spent limit.
        let spent: String
    }

    /// What `step` lights in the sample.
    public static func spots(for step: Step, in sample: Sample) -> [Spot] {
        func rows(_ id: String) -> [Spot] {
            sample.glance.providers.flatMap(\.accounts).first { $0.id == id }
                .map { $0.groups.flatMap(\.limits).map { Spot.limit(account: id, key: $0.row.key) } } ?? []
        }
        switch step {
        case .row: return Array(rows(sample.ordinary).prefix(1))
        case .color: return [sample.busy, sample.spent].flatMap { [Spot.accountLine($0)] + rows($0) }
        case .resetTime: return rows(sample.busy)
        case .accountLine: return [.accountLine(sample.busy)]
        case .tabs: return [.tabs]
        }
    }

    /// The sample list: two tools, each with several accounts, holding every state the steps
    /// explain. Made by the same rules as a real list (`UsageBoard`, `UsageGlance`), so it can never
    /// show something the app would not. Its times are relative to `now`.
    public static func sample(now: Date) -> Sample {
        func window(_ minutes: Int, used: Double, resetsIn seconds: TimeInterval, scope: String? = nil) -> UsageWindow {
            UsageWindow(scope: scope, durationMinutes: minutes, usedPercent: used,
                        resetsAt: now.addingTimeInterval(seconds))
        }
        func reading(_ provider: UsageProvider, _ ref: String, _ windows: [UsageWindow] = [],
                     authentication: UsageAuthentication = .subscription) -> AccountUsage {
            AccountUsage(id: "\(provider.rawValue):\(ref)", provider: provider, accountRef: ref, label: ref,
                         plan: nil, windows: windows, state: windows.isEmpty ? .notReporting : .ok,
                         readAt: now, toolVersion: nil, authentication: authentication)
        }
        func claude(_ id: String, _ name: String, inUse: Bool = false,
                    _ windows: [UsageWindow] = []) -> UsageAccountPresentation {
            UsageAccountPresentation(usage: reading(.claude, "app:\(id)", windows), name: name, email: nil,
                                     environment: .app, login: .saved, badgeActive: inUse, owner: .claude(id))
        }
        func codex(_ id: String, _ name: String, inUse: Bool = false,
                   login: UsageAccountPresentation.Login = .saved,
                   authentication: UsageAuthentication = .subscription,
                   _ windows: [UsageWindow] = []) -> UsageAccountPresentation {
            UsageAccountPresentation(usage: reading(.codex, id, windows, authentication: authentication),
                                     name: name, email: nil, environment: .app, login: login,
                                     badgeActive: inUse, owner: .codex(id))
        }
        let hour: TimeInterval = 3600, day: TimeInterval = 86_400, session = 300, week = 10_080

        let main = codex("sample-main", "alex.kim@example.com", inUse: true, [
            window(session, used: 20, resetsIn: hour + 25 * 60),
            window(week, used: 31, resetsIn: 4 * day + 8 * hour),
        ])
        let work = codex("sample-work", "Work", inUse: true, [
            window(session, used: 92, resetsIn: hour + 12 * 60),
            window(week, used: 64, resetsIn: 3 * day + hour),
        ])
        let side = codex("sample-side", "Side project", [
            window(session, used: 100, resetsIn: 25 * 60),
            window(week, used: 41, resetsIn: 4 * day),
        ])
        let accounts = [
            claude("sample-personal", "Personal", inUse: true, [
                window(week, used: 75, resetsIn: 2 * day + 3 * hour),
                window(week, used: 3, resetsIn: 2 * day + 3 * hour, scope: "Fable"),
            ]),
            claude("sample-work", "Work", inUse: true),
            claude("sample-side", "Side project"),
            claude("sample-archive", "Archive"),
            main, work, side,
            codex("sample-api", L10n.t(.codexApiKeyName, ".codex_second"), authentication: .apiKey),
            codex("sample-test", "~/.codex-test", login: .requiresSignIn),
        ]

        // Addresses are masked whatever the user's own setting: these are nobody's.
        let board = UsageBoard(accounts: accounts, readings: accounts.map(\.usage), refreshing: false,
                               boundClaudeAccountIDs: ["sample-personal"], codexInstalled: true,
                               enabledProviders: [], showEmails: false, now: now)
        let glance = UsageGlance(
            board,
            pace: [UsagePriority.key(work.usage, work.usage.windows[0]): .depleting(at: now.addingTimeInterval(20 * 60))],
            pins: [UsagePriority.key(main.usage, main.usage.windows[1])],
            held: { _, _ in nil }, warnAt: 80, now: now)
        return Sample(glance: glance, ordinary: main.id, busy: work.id, spent: side.id)
    }
}

// MARK: - What the steps say

extension ReadingGuide {
    /// The step's sentences, a paragraph each. The tab and the settings item are called by the
    /// app's own names for them, so the guide can never name something the screen does not show.
    public static func text(for step: Step, language: AppLanguage = L10n.language) -> [String] {
        func t(_ key: L10nKey, _ args: CVarArg...) -> String { L10n.string(key, language: language, args) }
        switch step {
        case .row: return [t(.guideStepRow)]
        case .color: return [t(.guideStepColor)]
        case .resetTime: return [t(.guideStepReset)]
        case .accountLine: return [t(.guideStepAccount)]
        case .tabs: return [t(.guideStepTabs, t(.tabUsage)), t(.guideStepTabsAgain, t(.guideTitle))]
        }
    }

    /// What VoiceOver says before a step's text: "How to read the list, step 2 of 5".
    public static func spokenTitle(for step: Step, language: AppLanguage = L10n.language) -> String {
        L10n.string(.guideStepA11y, language: language,
                    [L10n.string(.guideTitle, language: language), step.number, Step.allCases.count])
    }

    /// One level of what is left, as the colour step draws it: an example and what it is called.
    public struct Level: Equatable, Sendable {
        public let left: Int
        public let role: UsageBarPalette.Role
        public let caption: String
    }

    /// The levels a bar goes through as it empties, by the user's own warning line: plenty, at the
    /// line, at the critical line, used up. A level the setting leaves no whole percent for is
    /// left out — the legend never shows a level the list cannot.
    public static func levels(warnAt: Double, language: AppLanguage = L10n.language) -> [Level] {
        func t(_ key: L10nKey, _ args: CVarArg...) -> String { L10n.string(key, language: language, args) }
        let warning = Int(UsageBarPalette.warningLine(warnAt: warnAt).rounded(.down))
        let critical = Int(UsageBarPalette.criticalLine(warnAt: warnAt).rounded(.down))
        let examples: [(left: Int, role: UsageBarPalette.Role, caption: String)] = [
            (62, .ample, t(.guideLevelAmple)),
            ((critical + warning + 2) / 2, .warning, t(.guideLevelBelow, warning, t(.guideLevelWarning))),
            (max(1, critical - 2), .critical, t(.guideLevelBelow, critical, t(.guideLevelCritical))),
            (0, .exhausted, t(.guideLevelSpent)),
        ]
        return examples.compactMap { example in
            let role = UsageBarPalette.role(usedPercent: Double(100 - example.left), warnAt: warnAt, stale: false)
            return role == example.role ? Level(left: example.left, role: role, caption: example.caption) : nil
        }
    }
}

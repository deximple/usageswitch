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

    /// A way through the guide.
    public enum Move: Equatable, Sendable { case next, back, skip }

    /// What the guide does with a key pressed in its window.
    public enum KeyAnswer: Equatable, Sendable {
        /// Not the guide's key: the window gets it.
        case pass
        /// The guide's key, and nothing happens.
        case taken
        case move(Move)
    }

    /// Return, Enter, → and Space go on, ← goes back, Esc skips.
    /// - A key held down counts once. Its repeats are taken and do nothing, so holding Return does
    ///   not run through the steps and end the guide — which never starts by itself again.
    /// - Tab is taken and does nothing, and Space is the guide's: with the keyboard's focus they
    ///   would reach and press the controls under the cover.
    /// - With ⌘, ⌃ or ⌥ a key is not the guide's (⌘Q still quits), and neither is any other key.
    public static func answer(toKeyCode keyCode: UInt16, withCommandKeys: Bool = false,
                              isRepeat: Bool = false) -> KeyAnswer {
        guard !withCommandKeys else { return .pass }
        let move: Move
        switch keyCode {
        case 36, 76, 124, 49: move = .next
        case 123: move = .back
        case 53: move = .skip
        case 48: return .taken
        default: return .pass
        }
        return isRepeat ? .taken : .move(move)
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

    /// Where the sample list should stand for `step` on a screen too short to show it whole: at
    /// the middle one of the spots the step lights, so the lit group stands in the middle. The
    /// list cannot be scrolled by hand while the guide is open. Nil for the tabs, which are not
    /// in the list.
    public static func scrollTarget(for step: Step, in sample: Sample) -> Spot? {
        let spots = spots(for: step, in: sample).filter { $0 != .tabs }
        return spots.isEmpty ? nil : spots[spots.count / 2]
    }

    /// The sample list: two tools, each with several accounts, holding every state the steps
    /// explain. Made by the same rules as a real list (`UsageBoard`, `UsageGlance`), so it can never
    /// show something the app would not. Its times are relative to `now`, and its levels are
    /// drawn by the user's own warning line — the same line the colour step's legend goes by, so
    /// the list and the legend beside it never disagree.
    public static func sample(now: Date, warnAt: Double) -> Sample {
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
            // Nearly used up at any warning line: the legend's own example of that level.
            window(session, used: Double(100 - nearlyUsedUp(warnAt: warnAt)), resetsIn: hour + 12 * 60),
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
            held: { _, _ in nil }, warnAt: warnAt, now: now)
        return Sample(glance: glance, ordinary: main.id, busy: work.id, spent: side.id)
    }

    /// The share left that shows the "nearly used up" level at this warning line: a little under
    /// the line where that level begins.
    static func nearlyUsedUp(warnAt: Double) -> Int {
        max(1, Int(UsageBarPalette.criticalLine(warnAt: warnAt).rounded(.down)) - 2)
    }
}

// MARK: - How it is drawn

/// The guide's measures and where its bubble stands, as plain data the view takes and the tests hold.
public enum ReadingGuideLook {
    public static let bubbleWidth: Double = 320
    /// The little point on the bubble's edge that touches what it explains.
    public static let notch: Double = 6
    /// How far the notch keeps from the bubble's corners.
    public static let notchInset: Double = 18
    /// The lit frame is this much larger than what it lights, on every side.
    public static let spotReach: Double = 4
    public static let spotRadius: Double = 7
    public static let bubbleRadius: Double = 10
    public static let bubblePadding: Double = 12
    public static let textSize: Double = 12

    /// How strongly everything but the lit frame is covered with black.
    public static func dim(dark: Bool) -> Double { dark ? 0.58 : 0.34 }

    /// The frame to light: the union of the spots' frames, a little larger; nil with nothing to light.
    public static func litFrame(around spots: [CGRect]) -> CGRect? {
        guard let first = spots.first else { return nil }
        return spots.dropFirst().reduce(first) { $0.union($1) }.insetBy(dx: -spotReach, dy: -spotReach)
    }

    public struct Placement: Equatable, Sendable {
        public let bubble: CGRect
        /// Where along the bubble's edge the notch points, in the container's coordinates.
        public let notchX: Double
        /// Under what it explains; otherwise over it.
        public let below: Bool
    }

    /// Where the bubble stands for a `spot` (the frame of what is lit, before its reach): right
    /// under it, the notch touching the lit frame, or over it when there is no room below. It
    /// never covers the spot unless the spot leaves room on neither side, and then it keeps
    /// inside the container on the side with more room.
    public static func place(spot: CGRect, bubbleHeight: Double, in container: CGSize) -> Placement {
        let gap = spotReach + notch
        let roomBelow = container.height - spot.maxY - gap
        let roomAbove = spot.minY - gap
        let below = bubbleHeight <= roomBelow || roomBelow >= roomAbove
        // Never above the container's top, whatever does not fit: the bubble reads from its first line.
        let top = max(0, below ? min(spot.maxY + gap, container.height - bubbleHeight)
                               : spot.minY - gap - bubbleHeight)
        let bubble = CGRect(x: (container.width - bubbleWidth) / 2, y: top, width: bubbleWidth, height: bubbleHeight)
        let notchX = min(max(spot.midX, bubble.minX + notchInset), bubble.maxX - notchInset)
        return Placement(bubble: bubble, notchX: notchX, below: below)
    }

    /// Where the bubble stands with nothing to point at: in the middle of the container. The
    /// guide's way on and way out are in the bubble, so there is always one.
    public static func placeAlone(bubbleHeight: Double, in container: CGSize) -> CGRect {
        CGRect(x: (container.width - bubbleWidth) / 2, y: max(0, (container.height - bubbleHeight) / 2),
               width: bubbleWidth, height: bubbleHeight)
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
        /// Where the level starts ("20% or less"); nil for plenty and for used up.
        public let threshold: String?
        /// What the level is called.
        public let word: String

        /// Both on one line: "20% or less · low".
        public var caption: String { [threshold, word].compactMap { $0 }.joined(separator: " · ") }
    }

    /// One ordinary row for the page that explains everything at once: a session with plenty left,
    /// made by the list's own rule.
    public static func exampleRow(now: Date) -> UsageBoardRow {
        let window = UsageWindow(durationMinutes: 300, usedPercent: 38, resetsAt: now.addingTimeInterval(72 * 60))
        let usage = AccountUsage(id: "codex:sample-row", provider: .codex, accountRef: "sample-row", label: "",
                                 plan: nil, windows: [window], state: .ok, readAt: now, toolVersion: nil)
        return UsageBoardRow(usage: usage, window: window, now: now, compact: true, pace: nil, held: nil,
                             pinned: false, warnAt: 80)
    }

    /// A reset time as the reset step draws it, with the strength the list would give it.
    public struct ResetExample: Equatable, Sendable {
        public let text: String
        public let step: ResetEmphasis.Step
    }

    /// Four reset times from far to near: the scale the reset step shows. They are limits read by
    /// the list's own rule, so the scale cannot show a strength the list does not use.
    public static func resetScale(settings: ResetEmphasisSettings = .standard) -> [ResetExample] {
        let now = Date(timeIntervalSinceReferenceDate: 0)
        let hour: TimeInterval = 3600, day: TimeInterval = 86_400
        let examples: [(minutes: Int, resetsIn: TimeInterval)] = [
            (10_080, 4 * day + 8 * hour), (10_080, 2 * day + 3 * hour), (300, hour + 12 * 60), (300, 59 * 60),
        ]
        return examples.map { example in
            let resetsAt = now.addingTimeInterval(example.resetsIn)
            let window = UsageWindow(durationMinutes: example.minutes, usedPercent: 30, resetsAt: resetsAt)
            return ResetExample(
                text: UsageText.compactCountdown(to: resetsAt, from: now),
                step: ResetEmphasis.step(window, among: [window], atWarning: false, now: now, settings: settings))
        }
    }

    /// The levels a bar goes through as it empties, by the user's own warning line: plenty, at the
    /// line, at the critical line, used up. A level the setting leaves no whole percent for is
    /// left out — the legend never shows a level the list cannot.
    public static func levels(warnAt: Double, language: AppLanguage = L10n.language) -> [Level] {
        func t(_ key: L10nKey, _ args: CVarArg...) -> String { L10n.string(key, language: language, args) }
        let warning = Int(UsageBarPalette.warningLine(warnAt: warnAt).rounded(.down))
        let critical = Int(UsageBarPalette.criticalLine(warnAt: warnAt).rounded(.down))
        let examples: [(left: Int, role: UsageBarPalette.Role, threshold: String?, word: String)] = [
            (62, .ample, nil, t(.guideLevelAmple)),
            ((critical + warning + 2) / 2, .warning, t(.guideLevelAtMost, warning), t(.guideLevelWarning)),
            (nearlyUsedUp(warnAt: warnAt), .critical, t(.guideLevelAtMost, critical), t(.guideLevelCritical)),
            (0, .exhausted, nil, t(.guideLevelSpent)),
        ]
        return examples.compactMap { example in
            let role = UsageBarPalette.role(usedPercent: Double(100 - example.left), warnAt: warnAt, stale: false)
            guard role == example.role else { return nil }
            return Level(left: example.left, role: role, threshold: example.threshold, word: example.word)
        }
    }
}

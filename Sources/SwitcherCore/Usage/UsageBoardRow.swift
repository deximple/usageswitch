import Foundation

/// One limit of one account, as a list shows it. Everything the row says is decided here — which
/// number, which mark, what stands in the reset column, what is said beneath it and aloud — so a
/// view only draws it, and anything else that shows the same limit says the same thing.
public struct UsageBoardRow: Equatable, Sendable {
    /// The one mark before the number. A state is never told by the bar's color alone, and a row
    /// carries one mark at a time: not current says more than the level, the level more than the pace.
    public enum Marker: Equatable, Sendable {
        /// The number is not a current reading. Only where the row has no line beneath to say so.
        case notCurrent
        /// The level of what is left: warning, critical or used up.
        case level(UsageBarPalette.Role)
        /// On course to run out before the reset, with room still left. Not in the menu, where the
        /// heading over the row says it.
        case runsOutEarly

        public var symbol: String {
            switch self {
            case .notCurrent: "clock"
            case .level(let role): role.symbol ?? "exclamationmark.triangle.fill"
            case .runsOutEarly: "exclamationmark.triangle.fill"
            }
        }
    }

    /// The key pins, alerts and the menu bar hold on to (`UsagePriority.key`).
    public let key: String
    /// The limit's name as the row has room for it.
    public let label: String
    /// Current, last known, or made wrong by a reset that has passed since the read.
    public let display: UsagePresentations.UsageWindowDisplay
    public let pinned: Bool
    /// The remaining share the row shows, 0…100; nil where it shows a dash.
    public let left: Int?
    /// The bar's level, by the number the row shows.
    public let role: UsageBarPalette.Role
    public let marker: Marker?
    /// The level's spoken name; nil when there is room or the reading is not current.
    public let levelLabel: String?
    /// When the limit runs out, if that is before its reset and the reading is current.
    public let runsOutAt: Date?
    /// The forecast that the limit runs out before it resets, from a measured pace or the limit's
    /// average (`UsageVerdict`). The menu says it on the heading over the row.
    public let verdict: UsageVerdict?
    /// The reset column: always the time to the reset, or a dash.
    public let resetText: String
    /// How strongly that time is written (`ResetEmphasis`): the nearer the reset, the stronger.
    public let resetEmphasis: ResetEmphasis.Step
    /// What does not fit a fixed column, for a line of its own where there is one: why a number
    /// is not current, or when the limit runs out.
    public let note: String?
    /// The details' line under the bar: the reset as a sentence, then the note.
    public let caption: String?
    /// The whole row in words, for help and VoiceOver.
    public let summary: String

    public var isCurrent: Bool { display == .current }

    /// `compact` is the menu's row of fixed columns; otherwise the row has a line beneath it.
    public init(usage: AccountUsage, window: UsageWindow, now: Date, compact: Bool,
                pace: UsagePace.Reading?, held: UsageBarPalette.Role?, pinned: Bool, warnAt: Double,
                emphasis: ResetEmphasisSettings = .standard) {
        let display = UsagePresentations.windowDisplay(usage, window, now: now)
        let stale = display != .current
        let role = UsageBarPalette.role(usedPercent: window.usedPercent, warnAt: warnAt,
                                        stale: stale, previous: held)
        // A spent limit is out, not running out: a pace that reaches the end "now" has nothing to add.
        // A limit held by a spent longer limit cannot be drawn on either (`UsageLimitHold`).
        let runsOutAt = stale || role == .exhausted || UsageLimitHold.isHeld(window, among: usage.windows, now: now) ? nil
            : pace.flatMap { UsagePace.runsOutEarly($0, window: window) }
        // The menu shows no remaining share for a reading that is not current — a dash, never a
        // gauge number; a number whose reset has passed is dropped everywhere.
        let left = display == .resetSinceRead || (compact && stale) ? nil : UsageText.percentLeft(window.usedPercent)
        let levelLabel = Self.levelLabel(role)
        let runOutText = runsOutAt.map {
            $0.timeIntervalSince(now) < 60 ? L10n.t(.usageRunsOutSoon)
                : L10n.t(.usageRunsOut, UsageText.countdown(to: $0, from: now))
        }

        self.key = UsagePriority.key(usage, window)
        self.label = Self.label(usage, window, compact: compact)
        self.display = display
        self.pinned = pinned
        self.left = left
        self.role = role
        self.levelLabel = levelLabel
        self.runsOutAt = runsOutAt
        let verdict = UsageVerdict.of(window, in: usage, pace: pace, now: now, warnAt: warnAt, emphasis: emphasis)
        self.verdict = verdict

        if stale {
            marker = compact ? .notCurrent : nil
        } else if levelLabel != nil {
            marker = .level(role)
        } else {
            marker = !compact && runsOutAt != nil ? .runsOutEarly : nil
        }

        // Always the real reset time, so the column keeps one width and the bars line up. A row
        // that is not current never shows a countdown.
        if !stale, let resetsAt = window.resetsAt {
            resetText = compact ? UsageText.compactCountdown(to: resetsAt, from: now)
                                : UsageText.countdown(to: resetsAt, from: now)
        } else {
            resetText = "—"
        }
        // A dash has nothing to stress.
        resetEmphasis = stale ? .plain : ResetEmphasis.step(
            window, among: usage.windows, atWarning: role.isAtWarning, now: now, settings: emphasis)

        let wideNote: String?
        if display == .resetSinceRead {
            wideNote = L10n.t(.usageResetSinceRead)
        } else if stale {
            wideNote = UsageText.updatedAgo(readAt: usage.readAt, now: now)
        } else {
            wideNote = runOutText
        }
        // The menu keeps all of that on the mark alone.
        note = compact ? nil : wideNote

        let resetSentence = stale ? nil : window.resetsAt.map {
            $0.timeIntervalSince(now) < 60 ? L10n.t(.usageRefreshingSoon)
                : L10n.t(.usageResetsIn, UsageText.countdown(to: $0, from: now))
        }
        let captionParts = [resetSentence, wideNote].compactMap { $0 }
        caption = captionParts.isEmpty ? nil : captionParts.joined(separator: " · ")

        // The full name, the remaining share, then either why the number is not current and how
        // old it is, or the level, the reset as a sentence and the run-out estimate.
        let value = left.map { L10n.t(.usageLeft, $0) } ?? "—"
        var parts: [String?] = [UsageText.name(of: window), pinned ? L10n.t(.usagePinnedA11y) : nil, value]
        let age = UsageText.updatedAgo(readAt: usage.readAt, now: now)
        switch display {
        case .resetSinceRead:
            parts += [L10n.t(.usageResetSinceRead), age]
        case .lastKnown where usage.spokenState(now: now) != .ok:
            parts += [L10n.t(.usageLastKnownA11y), age, UsageText.reason(for: usage, now: now)]
        case .current:
            parts += [levelLabel, window.resetsAt.flatMap { UsageText.resetsInClause($0, now: now) },
                      compact ? verdict.map { Self.spoken($0, now: now) } : runOutText]
        case .lastKnown:
            parts += [L10n.t(.usageStaleA11y), age]
        }
        summary = parts.compactMap { $0 }.joined(separator: ", ")
    }

    /// The verdict as a clause of the row's spoken form, saying what it is measured from.
    private static func spoken(_ verdict: UsageVerdict, now: Date) -> String {
        switch verdict.basis {
        case .recentPace:
            return verdict.at.timeIntervalSince(now) < 60 ? L10n.t(.usageRunsOutSoon)
                : L10n.t(.usageRunsOut, UsageText.countdown(to: verdict.at, from: now))
        case .windowAverage:
            // An average is never known to the minute: under a minute is still "a minute".
            let moment = max(verdict.at, now.addingTimeInterval(60))
            return L10n.t(.usageRunsOutAverage, UsageText.countdown(to: moment, from: now))
        }
    }

    /// The level's spoken name, so it never rides on color alone; nil when ample or not current.
    private static func levelLabel(_ role: UsageBarPalette.Role) -> String? {
        switch role {
        case .warning: L10n.t(.usageWarnA11y)
        case .critical: L10n.t(.usageCriticalA11y)
        case .exhausted: L10n.t(.usageExhaustedA11y)
        case .stale, .ample: nil
        }
    }

    /// Gemini's metric scopes like `gemini-2.5-pro [input]` are too long to read in a row: they
    /// become `IN <model>` / `OUT <model>`, dropping the bracketed metric and only the leading
    /// `gemini-`, and keeping the rest of the model and version. Any other provider or shape keeps
    /// its name.
    private static func label(_ usage: AccountUsage, _ window: UsageWindow, compact: Bool) -> String {
        let fallback = compact ? UsageText.compactName(of: window, among: usage.windows)
                               : UsageText.name(of: window)
        guard usage.provider == .gemini, let scope = window.scope else { return fallback }
        let metrics: [(suffix: String, tag: String)] = [(" [input]", "IN"), (" [output]", "OUT")]
        for metric in metrics where scope.hasSuffix(metric.suffix) {
            var stem = String(scope.dropLast(metric.suffix.count))
            if stem.hasPrefix("gemini-") { stem.removeFirst("gemini-".count) }
            let trimmed = stem.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? fallback : "\(metric.tag) \(trimmed)"
        }
        return fallback
    }
}

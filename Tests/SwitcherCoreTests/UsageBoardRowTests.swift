import Foundation
import Testing
@testable import SwitcherCore

@Suite("A limit row says the same thing wherever it is shown")
struct UsageBoardRowTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func window(used: Double, resetsIn: TimeInterval? = 3600, scope: String? = nil,
                        minutes: Int? = 300) -> UsageWindow {
        UsageWindow(scope: scope, durationMinutes: minutes, usedPercent: used,
                    resetsAt: resetsIn.map(now.addingTimeInterval))
    }

    private func usage(_ windows: [UsageWindow], provider: UsageProvider = .codex, state: UsageState = .ok,
                       age: TimeInterval = 0) -> AccountUsage {
        AccountUsage(id: "\(provider.rawValue):a", provider: provider, accountRef: "a", label: "Work",
                     plan: nil, windows: windows, state: state, readAt: now.addingTimeInterval(-age),
                     toolVersion: nil)
    }

    private func row(_ window: UsageWindow, in usage: AccountUsage? = nil, compact: Bool = true,
                     pace: UsagePace.Reading? = nil, held: UsageBarPalette.Role? = nil,
                     pinned: Bool = false) -> UsageBoardRow {
        UsageBoardRow(usage: usage ?? self.usage([window]), window: window, now: now, compact: compact,
                      pace: pace, held: held, pinned: pinned, warnAt: 80)
    }

    // MARK: - A current reading

    @Test func aCurrentReadingShowsWhatIsLeftAndWhenItResets() {
        let limit = window(used: 31, resetsIn: 3600 + 12 * 60)
        let compact = row(limit)
        #expect(compact.isCurrent)
        #expect(compact.left == 69)
        #expect(compact.role == .ample)
        #expect(compact.marker == nil)
        #expect(compact.resetText == UsageText.compactCountdown(to: limit.resetsAt!, from: now))
        #expect(compact.note == nil)
        // The wide row writes the reset in the reader's language; the menu keeps the short form.
        #expect(row(limit, compact: false).resetText == UsageText.countdown(to: limit.resetsAt!, from: now))
    }

    @Test func aLimitWithNoResetShowsADashInTheResetColumn() {
        #expect(row(window(used: 31, resetsIn: nil)).resetText == "—")
    }

    /// A spent limit is out, not running out: a pace that reaches the end "now" adds nothing to say.
    @Test func aSpentLimitIsNotSaidToBeRunningOut() {
        let spent = row(window(used: 100), compact: false, pace: .depleting(at: now))
        #expect(spent.runsOutAt == nil)
        #expect(spent.note == nil)
        #expect(spent.marker == .level(.exhausted))
        #expect(!spent.summary.contains(L10n.t(.usageRunsOutSoon)))
    }

    /// A short limit held by a spent longer limit cannot be drawn on: it has no run-out warning
    /// anywhere, agreeing with its verdict and reset emphasis.
    @Test func aHeldLimitIsNotSaidToBeRunningOut() {
        let session = window(used: 40, resetsIn: 7200, minutes: 300)
        let spentWeek = window(used: 100, resetsIn: 3 * 86400, minutes: 10080)
        let account = usage([session, spentWeek])
        let pace = UsagePace.Reading.depleting(at: now.addingTimeInterval(1800))

        for compact in [false, true] {
            let held = row(session, in: account, compact: compact, pace: pace)
            #expect(held.runsOutAt == nil)
            #expect(held.verdict == nil)
            #expect(held.marker == nil)
            #expect(held.note == nil)
            #expect(held.resetEmphasis == .far)
            #expect(!held.summary.contains(L10n.t(.usageRunsOut, UsageText.countdown(to: now.addingTimeInterval(1800), from: now))))
        }
    }

    // MARK: - The mark before the number

    /// Each level has its own mark, so the level never rides on the bar's colour alone.
    @Test(arguments: [(85.0, UsageBarPalette.Role.warning), (95.0, .critical), (100.0, .exhausted)])
    func aLowLimitCarriesItsLevelsMark(used: Double, role: UsageBarPalette.Role) throws {
        let low = row(window(used: used))
        #expect(low.role == role)
        #expect(low.marker == .level(role))
        #expect(low.marker?.symbol == role.symbol)
        let spoken = try #require(low.levelLabel)
        #expect(low.summary.contains(spoken))
    }

    /// With room still left, a limit on course to run out before its reset is marked for that, and
    /// the line beneath says when. In the menu the heading over the row says it: the row carries the
    /// verdict as a value and in its spoken form, with no mark and no line of its own.
    @Test func aLimitRunningOutEarlyIsMarkedWhileItStillHasRoom() throws {
        let limit = window(used: 40, resetsIn: 7200)
        let at = now.addingTimeInterval(1800)
        let wide = row(limit, compact: false, pace: .depleting(at: at))
        #expect(wide.runsOutAt == at)
        #expect(wide.marker == .runsOutEarly)
        let said = try #require(wide.note)
        #expect(said == L10n.t(.usageRunsOut, UsageText.countdown(to: at, from: now)))
        #expect(wide.summary.contains(said))

        let menu = row(limit, pace: .depleting(at: at))
        #expect(menu.verdict?.at == at)
        #expect(menu.verdict?.basis == .recentPace)
        #expect(menu.marker == nil)
        #expect(menu.note == nil)
        #expect(menu.summary.contains(said))
    }

    /// A verdict from the limit's average is spoken as an average, never as "at this pace".
    @Test func anAverageVerdictIsSpokenAsAnAverage() throws {
        let limit = window(used: 70, resetsIn: 9000)
        let menu = row(limit)
        let verdict = try #require(menu.verdict)
        #expect(verdict.basis == .windowAverage)
        let time = UsageText.countdown(to: verdict.at, from: now)
        #expect(menu.summary.hasSuffix(", " + L10n.t(.usageRunsOutAverage, time)))
        #expect(L10n.t(.usageRunsOutAverage, time) != L10n.t(.usageRunsOut, time))
    }

    @Test func runningOutAfterTheResetIsNotRunningOut() {
        let onTrack = row(window(used: 40, resetsIn: 1800), pace: .depleting(at: now.addingTimeInterval(7200)))
        #expect(onTrack.runsOutAt == nil)
        #expect(onTrack.marker == nil)
    }

    /// One mark at a time: the level says more than the pace, and "not current" says more than both.
    @Test func theLevelsMarkComesBeforeThePaceMark() {
        let low = row(window(used: 92, resetsIn: 7200), pace: .depleting(at: now.addingTimeInterval(600)))
        #expect(low.marker == .level(.critical))
        #expect(low.runsOutAt != nil)
    }

    // MARK: - A reading that is not current

    /// A failed read keeps the last numbers, greyed. The menu's fixed columns have no room to say
    /// how old they are, so the menu shows no number at all: a clock and a dash.
    @Test func theMenuShowsNoNumberForAReadingThatIsNotCurrent() {
        let limit = window(used: 31)
        let failed = usage([limit], state: .failed(.timeout), age: 900)
        let compact = row(limit, in: failed)
        #expect(!compact.isCurrent)
        #expect(compact.display == .lastKnown)
        #expect(compact.left == nil)
        #expect(compact.marker == .notCurrent)
        #expect(compact.resetText == "—")
        #expect(compact.role == .stale)
        #expect(compact.runsOutAt == nil)
    }

    /// Numbers held through a failed read are current for ten minutes; after that the row reads out why.
    @Test func aHeldNumberIsReadOutWithItsReasonOnceItIsTooOld() throws {
        let limit = window(used: 31)
        let reason = try #require(UsageText.reason(.failed(.network), provider: .codex))
        let current = row(limit, in: usage([limit]).held(age: 330, now: now))
        #expect(current.isCurrent && current.left == 69 && !current.summary.contains(reason))
        let old = row(limit, in: usage([limit]).held(age: 660, now: now))
        #expect(old.marker == .notCurrent && old.left == nil)
        #expect(old.summary.contains(L10n.t(.usageLastKnownA11y)) && old.summary.contains(reason))
    }

    /// With a line beneath, the last-known number stays and the line says how old it is.
    @Test func theWideRowKeepsTheLastKnownNumberAndSaysItsAge() {
        let limit = window(used: 31)
        let failed = usage([limit], state: .failed(.timeout), age: 900)
        let wide = row(limit, in: failed, compact: false, pace: .depleting(at: now.addingTimeInterval(60)))
        #expect(wide.left == 69)
        #expect(wide.marker == nil)
        #expect(wide.resetText == "—")
        #expect(wide.note == UsageText.updatedAgo(readAt: failed.readAt, now: now))
        #expect(wide.summary.contains(L10n.t(.usageLastKnownA11y)))
    }

    /// A reset that has passed since the read makes the number wrong, not just old: no row shows it.
    @Test func aNumberWhoseResetHasPassedIsNotShownAnywhere() {
        let passed = window(used: 80, resetsIn: -60)
        for compact in [true, false] {
            let stale = row(passed, compact: compact)
            #expect(stale.display == .resetSinceRead)
            #expect(stale.left == nil)
            #expect(stale.resetText == "—")
        }
        #expect(row(passed, compact: false).note == L10n.t(.usageResetSinceRead))
        #expect(row(passed).summary.contains(L10n.t(.usageResetSinceRead)))
    }

    // MARK: - The name

    /// Gemini's metric scopes are too long for a row: the metric becomes IN or OUT before the model.
    @Test func geminiMetricScopesAreShortened() {
        let input = window(used: 10, scope: "gemini-2.5-pro [input]")
        let output = window(used: 10, scope: "gemini-2.5-flash [output]")
        let other = window(used: 10, scope: "Fable")
        let gemini = usage([input, output, other], provider: .gemini)
        #expect(row(input, in: gemini).label == "IN 2.5-pro")
        #expect(row(output, in: gemini).label == "OUT 2.5-flash")
        #expect(row(other, in: gemini).label == UsageText.compactName(of: other, among: gemini.windows))
        // Another provider's scope is left as it is, even when it looks the same.
        let codex = usage([input], provider: .codex)
        #expect(row(input, in: codex).label == UsageText.compactName(of: input, among: codex.windows))
    }

    @Test func theWideRowUsesTheFullName() {
        let scoped = window(used: 10, scope: "Fable", minutes: 10080)
        #expect(row(scoped, compact: false).label == UsageText.name(of: scoped))
    }

    // MARK: - What is said aloud

    @Test func aPinnedRowSaysSoAloud() {
        let limit = window(used: 31)
        #expect(row(limit, pinned: true).pinned)
        #expect(row(limit, pinned: true).summary.contains(L10n.t(.usagePinnedA11y)))
        #expect(!row(limit).summary.contains(L10n.t(.usagePinnedA11y)))
    }

    /// The spoken form is whole: the full name, what is left, and the reset as a sentence.
    @Test func theSpokenFormOfACurrentRowIsWhole() {
        let limit = window(used: 31, resetsIn: 3600, scope: "Fable", minutes: 10080)
        let said = row(limit).summary
        #expect(said.hasPrefix(UsageText.name(of: limit)))
        #expect(said.contains(L10n.t(.usageLeft, 69)))
        #expect(said.contains(UsageText.resetsInClause(limit.resetsAt!, now: now) ?? "?"))
    }

    /// The key is the one pins, alerts and the menu bar already hold on to.
    @Test func theRowKeepsTheKeyEverythingElseUses() {
        let limit = window(used: 31)
        let account = usage([limit])
        #expect(row(limit, in: account).key == UsagePriority.key(account, limit))
    }
}

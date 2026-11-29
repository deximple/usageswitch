import Foundation
import Testing
@testable import SwitcherCore

private let hour: TimeInterval = 3600
private let day: TimeInterval = 86_400

@Suite("Which limits are on course to run out before they reset")
struct UsageVerdictTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func window(minutes: Int? = 300, resetsIn: TimeInterval? = 2.5 * hour, used: Double,
                        scope: String? = nil) -> UsageWindow {
        UsageWindow(scope: scope, durationMinutes: minutes, usedPercent: used,
                    resetsAt: resetsIn.map(now.addingTimeInterval))
    }

    private func usage(_ windows: [UsageWindow], state: UsageState = .ok, age: TimeInterval = 0) -> AccountUsage {
        AccountUsage(id: "codex:a", provider: .codex, accountRef: "a", label: "Work", plan: nil,
                     windows: windows, state: state, readAt: now.addingTimeInterval(-age), toolVersion: nil)
    }

    private func verdict(_ window: UsageWindow, among windows: [UsageWindow]? = nil,
                         pace: UsagePace.Reading? = nil, state: UsageState = .ok,
                         age: TimeInterval = 0) -> UsageVerdict? {
        UsageVerdict.of(window, in: usage(windows ?? [window], state: state, age: age), pace: pace,
                        now: now, warnAt: 80)
    }

    private func after(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(seconds) }

    // MARK: - Where a verdict comes from

    /// Two readings a few minutes apart say the limit empties before it resets.
    @Test func aMeasuredPaceThatEmptiesTheLimitBeforeItsResetIsAVerdict() {
        let limit = window(used: 40)
        let made = verdict(limit, pace: .depleting(at: after(40 * 60)))
        #expect(made == UsageVerdict(windowKey: UsagePriority.key(usage([limit]), limit), at: after(40 * 60),
                                     basis: .recentPace, stressed: true))
        // On course to last past the reset, and the average agrees: nothing to say.
        #expect(verdict(limit, pace: .depleting(at: after(3 * hour))) == nil)
    }

    /// Without a measured run-out, the limit's own average so far speaks — the same forecast the
    /// Guide's outlook uses, so a row and the Guide never disagree.
    @Test(arguments: [UsagePace.Reading?.none, .unknown, .steady, .depleting(at: Date(timeIntervalSince1970: 1_900_000_000))])
    func theLimitsAverageSpeaksWhenNoMeasuredPaceRunsOut(pace: UsagePace.Reading?) throws {
        let limit = window(used: 70)
        let expected = try #require(UsageForecast.projection(limit, now: now)?.runsOutAt)
        let made = try #require(verdict(limit, pace: pace))
        #expect(made.basis == .windowAverage)
        #expect(made.at == expected)
    }

    /// The average of a limit that has barely started says nothing yet.
    @Test func anAverageTooYoungIsNoVerdict() {
        #expect(verdict(window(resetsIn: 4.9 * hour, used: 10)) == nil)
        #expect(verdict(window(used: 20)) == nil)
    }

    // MARK: - Limits that get no verdict

    /// At the warning line the bar's colour and mark already speak: no average verdict there. A
    /// measured pace is still said, as the row says it today.
    @Test func atTheWarningLineOnlyAMeasuredPaceIsSaid() {
        let low = window(used: 85)
        #expect(UsageForecast.projection(low, now: now)?.runsOutAt != nil)
        #expect(verdict(low) == nil)
        #expect(verdict(low, pace: .depleting(at: after(20 * 60)))?.basis == .recentPace)
    }

    /// A spent limit is out, not running out.
    @Test func aSpentLimitHasNoVerdict() {
        #expect(verdict(window(used: 100), pace: .depleting(at: after(60))) == nil)
        #expect(verdict(window(used: 99.6), pace: .depleting(at: after(60))) == nil)
    }

    /// A reading that is not current forecasts nothing: not a failed one, not an aged one, not a
    /// number whose reset has passed.
    @Test func aReadingThatIsNotCurrentHasNoVerdict() {
        let limit = window(used: 70)
        #expect(verdict(limit, state: .failed(.timeout)) == nil)
        #expect(verdict(limit, age: UsagePresentations.verifiedAgeLimit + 1) == nil)
        #expect(verdict(window(resetsIn: -60, used: 70), pace: .depleting(at: after(60))) == nil)
        #expect(verdict(window(used: .nan), pace: .depleting(at: after(60))) == nil)
    }

    // MARK: - The same forecast the Guide makes

    /// No rule of its own: for limits with room, an account's earliest verdict is the run-out the
    /// Guide's outlook lists for that account — the same limit, the same moment, the same basis.
    @Test func itAgreesWithTheGuidesOutlook() throws {
        let session = window(used: 70)
        let week = window(minutes: 10_080, resetsIn: 4 * day, used: 30)
        let reading = usage([session, week])
        let pace = [UsagePriority.key(reading, week): UsagePace.Reading.depleting(at: after(2 * day))]
        let verdicts = reading.windows.compactMap {
            UsageVerdict.of($0, in: reading, pace: pace[UsagePriority.key(reading, $0)], now: now, warnAt: 80)
        }
        #expect(verdicts.map(\.basis) == [.windowAverage, .recentPace])

        let outlook = try #require(
            SuggestionOutlook.runOuts(usages: [reading], pace: pace, now: now, warnThreshold: 80).first)
        let earliest = try #require(UsageVerdict.earliest(verdicts))
        #expect(earliest.windowKey == outlook.windowKey)
        #expect(earliest.at == outlook.at)
        #expect(earliest.basis == outlook.basis)
    }

    /// A limit that cannot be drawn on — a longer one over it is spent — is not running out.
    @Test func aLimitHeldByALongerSpentOneHasNoVerdict() {
        let session = window(used: 70)
        let weekSpent = window(minutes: 10_080, resetsIn: 3 * day, used: 100)
        #expect(verdict(session, among: [session, weekSpent]) == nil)
        #expect(verdict(session, among: [session, weekSpent], pace: .depleting(at: after(20 * 60))) == nil)
        #expect(verdict(session, among: [session, window(minutes: 10_080, resetsIn: 3 * day, used: 50)]) != nil)
    }

    // MARK: - How strongly it is said

    /// The short form is bold exactly when a reset that near would be: under an hour on a short
    /// limit, under a day on a long one. Twenty minutes and two days do not weigh the same.
    @Test func itIsStressedWhenAsNearAsABoldReset() {
        let session = window(used: 40)
        #expect(verdict(session, pace: .depleting(at: after(hour - 1)))?.stressed == true)
        #expect(verdict(session, pace: .depleting(at: after(hour)))?.stressed == false)

        let week = window(minutes: 10_080, resetsIn: 4 * day, used: 40)
        #expect(verdict(week, pace: .depleting(at: after(day - 1)))?.stressed == true)
        #expect(verdict(week, pace: .depleting(at: after(2 * day)))?.stressed == false)
    }

    @Test func theStressFollowsTheSettingsThresholds() {
        let wide = ResetEmphasisSettings(mode: .resetNear, long: ResetEmphasisSettings.standard.long,
                                         short: .init(near: 4 * hour, nearer: 3 * hour, nearest: 2 * hour))
        let session = window(used: 40)
        let made = UsageVerdict.of(session, in: usage([session]), pace: .depleting(at: after(1.5 * hour)),
                                   now: now, warnAt: 80, emphasis: wide)
        #expect(made?.stressed == true)
    }

    /// The weight is the forecast's own nearness. Which reset times are stressed is a separate
    /// choice: turning that off does not make a run-out twenty minutes away any less near.
    @Test func theStressDoesNotDependOnWhichResetTimesAreStressed() {
        let session = window(used: 40)
        for mode in ResetEmphasisSettings.Mode.allCases {
            let settings = ResetEmphasisSettings(mode: mode, long: ResetEmphasisSettings.standard.long,
                                                 short: ResetEmphasisSettings.standard.short)
            let made = UsageVerdict.of(session, in: usage([session]), pace: .depleting(at: after(1200)),
                                       now: now, warnAt: 80, emphasis: settings)
            #expect(made?.stressed == true)
        }
    }

    /// A limit that says neither how long it is nor when it resets is weighed as a long one.
    @Test func aLimitWithNoLengthAndNoResetIsWeighedAsALongOne() {
        let open = window(minutes: nil, resetsIn: nil, used: 40)
        #expect(verdict(open, pace: .depleting(at: after(2 * hour)))?.stressed == true)
        #expect(verdict(open, pace: .depleting(at: after(2 * day)))?.stressed == false)
    }

    // MARK: - One to a heading

    /// A heading over several limits carries the earliest verdict only.
    @Test func theEarliestOfSeveralIsTheOneSaid() {
        let later = UsageVerdict(windowKey: "a", at: after(2 * hour), basis: .windowAverage, stressed: false)
        let sooner = UsageVerdict(windowKey: "b", at: after(20 * 60), basis: .recentPace, stressed: true)
        let tie = UsageVerdict(windowKey: "a2", at: after(20 * 60), basis: .recentPace, stressed: true)
        #expect(UsageVerdict.earliest([later, sooner]) == sooner)
        #expect(UsageVerdict.earliest([sooner, tie]) == tie)
        #expect(UsageVerdict.earliest([]) == nil)
    }

    // MARK: - The time, as a forecast writes it

    /// A forecast is not known to the minute: past three hours it is written in hours.
    @Test(arguments: [
        (1200, "20m"), (10_740, "2h 59m"), (10_800, "3h"), (12_000, "3h"), (86_340, "23h"),
        (196_200, "2d 6h"), (86_400, "1d"),
    ] as [(TimeInterval, String)])
    func aForecastPastThreeHoursIsWrittenInHours(seconds: TimeInterval, expected: String) {
        #expect(UsageText.forecastCountdown(to: after(seconds), from: now) == expected)
    }

    @Test func aForecastUnderAMinuteIsNow() {
        #expect(UsageText.forecastCountdown(to: after(30), from: now) == UsageText.compactCountdown(to: after(30), from: now))
    }
}

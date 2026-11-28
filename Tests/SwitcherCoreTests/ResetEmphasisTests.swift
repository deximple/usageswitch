import Foundation
import Testing
@testable import SwitcherCore

private let hour: TimeInterval = 3600
private let day: TimeInterval = 86_400

@Suite("A reset time is written stronger the nearer it is")
struct ResetEmphasisTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func window(minutes: Int?, resetsIn: TimeInterval?, used: Double = 30,
                        scope: String? = nil) -> UsageWindow {
        UsageWindow(scope: scope, durationMinutes: minutes, usedPercent: used,
                    resetsAt: resetsIn.map(now.addingTimeInterval))
    }

    private func step(_ window: UsageWindow, among windows: [UsageWindow]? = nil, atWarning: Bool = false,
                      settings: ResetEmphasisSettings = .standard) -> ResetEmphasis.Step {
        ResetEmphasis.step(window, among: windows ?? [window], atWarning: atWarning, now: now, settings: settings)
    }

    private func mode(_ mode: ResetEmphasisSettings.Mode) -> ResetEmphasisSettings {
        ResetEmphasisSettings(mode: mode, long: ResetEmphasisSettings.standard.long,
                              short: ResetEmphasisSettings.standard.short)
    }

    // MARK: - The thresholds

    /// A long limit: under 3 days a little clearer, under 2 days body ink, under a day bold. Each
    /// threshold is "under", so the time written `3d` is still far.
    @Test(arguments: [
        (259_200, .far), (259_199, .near), (172_800, .near), (172_799, .nearer),
        (86_400, .nearer), (86_399, .nearest),
    ] as [(TimeInterval, ResetEmphasis.Step)])
    func aLongLimitStepsUpUnderThreeTwoAndOneDays(resetsIn: TimeInterval, expected: ResetEmphasis.Step) {
        #expect(step(window(minutes: 10_080, resetsIn: resetsIn)) == expected)
        #expect(step(window(minutes: 43_200, resetsIn: resetsIn)) == expected)
    }

    /// A short limit: under 2 hours, under an hour and a half, under an hour.
    @Test(arguments: [
        (7200, .far), (7199, .near), (5400, .near), (5399, .nearer), (3600, .nearer), (3599, .nearest),
    ] as [(TimeInterval, ResetEmphasis.Step)])
    func aShortLimitStepsUpUnderTwoOneAndAHalfAndOneHours(resetsIn: TimeInterval, expected: ResetEmphasis.Step) {
        #expect(step(window(minutes: 300, resetsIn: resetsIn)) == expected)
    }

    /// A day's limit is always under a day from its reset: by the long thresholds it would be bold
    /// from the moment it starts. It is read by the short ones.
    @Test func aDailyLimitUsesTheShortThresholds() {
        #expect(step(window(minutes: 1440, resetsIn: 20 * hour)) == .far)
        #expect(step(window(minutes: 1440, resetsIn: 50 * 60)) == .nearest)
    }

    /// A limit of some other known length goes by that length: over a day is long.
    @Test func aLimitOfAnotherLengthGoesByItsLength() {
        #expect(step(window(minutes: 3 * 1440, resetsIn: 30 * hour)) == .nearer)
        #expect(step(window(minutes: 8 * 60, resetsIn: 3 * hour)) == .far)
    }

    /// A limit whose length is unknown is long when its reset is five hours away or more — no
    /// session lasts longer — and short otherwise.
    @Test func aLimitOfUnknownLengthGoesByHowFarItsResetIs() {
        #expect(step(window(minutes: nil, resetsIn: 5 * hour)) == .nearest)
        #expect(step(window(minutes: nil, resetsIn: 5 * hour - 1)) == .far)
        #expect(step(window(minutes: nil, resetsIn: 50 * 60)) == .nearest)
        #expect(step(window(minutes: nil, resetsIn: 4 * day)) == .far)
    }

    // MARK: - The exceptions

    /// On a spent limit the one thing to read is when it can be used again: never dimmed.
    @Test func aSpentLimitsResetIsNeverDimmed() {
        #expect(step(window(minutes: 10_080, resetsIn: 5 * day, used: 100)) == .nearer)
        #expect(step(window(minutes: 10_080, resetsIn: 2.5 * day, used: 100)) == .nearer)
        #expect(step(window(minutes: 10_080, resetsIn: 12 * hour, used: 100)) == .nearest)
        #expect(step(window(minutes: 300, resetsIn: 4 * hour, used: 99.6)) == .nearer)
    }

    /// A limit that cannot be drawn on because a longer one over it is spent: its reset changes
    /// nothing, so it is not stressed however near it is.
    @Test func aLimitHeldByALongerSpentOneIsNotStressed() {
        let session = window(minutes: 300, resetsIn: 20 * 60)
        let weekSpent = window(minutes: 10_080, resetsIn: 3 * day, used: 100)
        #expect(step(session, among: [session, weekSpent]) == .far)
        // Spent itself and held: still nothing to wait for on this row.
        let sessionSpent = window(minutes: 300, resetsIn: 20 * 60, used: 100)
        #expect(step(sessionSpent, among: [sessionSpent, weekSpent]) == .far)
        // The longer limit keeps its own emphasis.
        #expect(step(weekSpent, among: [session, weekSpent]) == .nearer)
    }

    @Test func aLimitIsHeldOnlyByALongerSpentLimitThatCoversIt() {
        let session = window(minutes: 300, resetsIn: 20 * 60)
        let opusSession = window(minutes: 300, resetsIn: 20 * 60, scope: "opus")
        let week = window(minutes: 10_080, resetsIn: 3 * day, used: 100)
        let opusWeek = window(minutes: 10_080, resetsIn: 3 * day, used: 100, scope: "opus")
        let all = [session, opusSession, week, opusWeek]

        #expect(UsageLimitHold.isHeld(session, among: [session, week], now: now))
        // The whole plan's limit covers every model's.
        #expect(UsageLimitHold.isHeld(opusSession, among: [opusSession, week], now: now))
        // One model's spent limit holds that model, not the plan or another model.
        #expect(UsageLimitHold.isHeld(opusSession, among: [session, opusSession, opusWeek], now: now))
        #expect(!UsageLimitHold.isHeld(session, among: [session, opusSession, opusWeek], now: now))
        #expect(!UsageLimitHold.isHeld(window(minutes: 300, resetsIn: 1200, scope: "sonnet"),
                                       among: [opusWeek], now: now))
        // Nothing holds the longest limit, and a limit with room holds nothing.
        #expect(!UsageLimitHold.isHeld(week, among: all, now: now))
        #expect(!UsageLimitHold.isHeld(session, among: [session, window(minutes: 10_080, resetsIn: 3 * day, used: 99)],
                                       now: now))
        // A number whose reset has passed is no longer a spent limit.
        #expect(!UsageLimitHold.isHeld(session, among: [session, window(minutes: 10_080, resetsIn: -60, used: 100)],
                                       now: now))
        // A spent limit that does not say when it resets is still spent.
        #expect(UsageLimitHold.isHeld(session, among: [session, window(minutes: 10_080, resetsIn: nil, used: 100)],
                                      now: now))
        // Which is longer is unknown without both lengths.
        #expect(!UsageLimitHold.isHeld(window(minutes: nil, resetsIn: 1200), among: [week], now: now))
    }

    // MARK: - The setting

    @Test func offWritesEveryResetTimeTheSame() {
        for resetsIn in [1200, 5 * day] as [TimeInterval] {
            #expect(step(window(minutes: 300, resetsIn: resetsIn), settings: mode(.off)) == .plain)
            #expect(step(window(minutes: 10_080, resetsIn: resetsIn, used: 100), settings: mode(.off)) == .plain)
        }
    }

    /// "When a limit is low" stresses only the rows at the warning line, however far their reset.
    @Test func whenALimitIsLowStressesOnlyRowsAtTheWarningLine() {
        let far = window(minutes: 10_080, resetsIn: 5 * day)
        #expect(step(far, atWarning: true, settings: mode(.limitLow)) == .nearest)
        #expect(step(far, atWarning: false, settings: mode(.limitLow)) == .plain)
        #expect(step(window(minutes: 300, resetsIn: 20 * 60), settings: mode(.limitLow)) == .plain)
        // A held limit is not stressed in this mode either.
        let session = window(minutes: 300, resetsIn: 20 * 60, used: 90)
        let weekSpent = window(minutes: 10_080, resetsIn: 3 * day, used: 100)
        #expect(step(session, among: [session, weekSpent], atWarning: true, settings: mode(.limitLow)) == .plain)
    }

    @Test func thresholdsComeFromTheSetting() {
        let custom = ResetEmphasisSettings(
            mode: .resetNear,
            long: .init(near: 6 * day, nearer: 4 * day, nearest: 2 * day),
            short: .init(near: 4 * hour, nearer: 3 * hour, nearest: 2 * hour))
        #expect(step(window(minutes: 10_080, resetsIn: 5 * day), settings: custom) == .near)
        #expect(step(window(minutes: 300, resetsIn: 1.5 * hour), settings: custom) == .nearest)
    }

    // MARK: - Nothing to stress

    @Test func aLimitWithNoResetAheadHasNothingToStress() {
        #expect(step(window(minutes: 300, resetsIn: nil)) == .plain)
        #expect(step(window(minutes: 300, resetsIn: -60)) == .plain)
    }

    // MARK: - On the row

    private func row(_ window: UsageWindow, among windows: [UsageWindow]? = nil, state: UsageState = .ok,
                     emphasis: ResetEmphasisSettings = .standard) -> UsageBoardRow {
        let usage = AccountUsage(id: "codex:a", provider: .codex, accountRef: "a", label: "Work", plan: nil,
                                 windows: windows ?? [window], state: state, readAt: now, toolVersion: nil)
        return UsageBoardRow(usage: usage, window: window, now: now, compact: true, pace: nil, held: nil,
                             pinned: false, warnAt: 80, emphasis: emphasis)
    }

    /// The row carries the step, so every surface that shows the row stresses the same reset times.
    @Test func theRowCarriesItsStep() {
        #expect(row(window(minutes: 300, resetsIn: 50 * 60)).resetEmphasis == .nearest)
        #expect(row(window(minutes: 10_080, resetsIn: 5 * day)).resetEmphasis == .far)
        let session = window(minutes: 300, resetsIn: 20 * 60)
        let weekSpent = window(minutes: 10_080, resetsIn: 3 * day, used: 100)
        #expect(row(session, among: [session, weekSpent]).resetEmphasis == .far)
        // The warning line is the row's own level.
        let low = window(minutes: 10_080, resetsIn: 5 * day, used: 85)
        #expect(row(low, emphasis: mode(.limitLow)).resetEmphasis == .nearest)
        #expect(row(window(minutes: 10_080, resetsIn: 5 * day, used: 40), emphasis: mode(.limitLow)).resetEmphasis == .plain)
    }

    /// A row that is not a current reading shows no countdown, so there is nothing to stress.
    @Test func aRowThatIsNotCurrentStressesNothing() {
        #expect(row(window(minutes: 300, resetsIn: 50 * 60), state: .failed(.timeout)).resetEmphasis == .plain)
    }
}

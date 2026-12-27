import Foundation
import Testing
@testable import SwitcherCore

extension AccountUsage {
    /// This reading as a row shows it at `now` when it was read `age` seconds before and the next read,
    /// 330 seconds after it, failed.
    func held(_ state: UsageState = .failed(.network), age: TimeInterval, asked: Bool = false, now: Date) -> AccountUsage {
        var before = self
        before.readAt = now.addingTimeInterval(-age)
        var failed = self
        failed.state = state
        failed.windows = []
        failed.readAt = min(before.readAt.addingTimeInterval(330), now)
        return UsageReadMerge.merged(failed, onto: before, asked: asked, now: failed.readAt)
    }
}

@Suite("What a row shows after a failed re-read")
struct UsageReadMergeTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    func at(_ seconds: TimeInterval) -> Date { Self.start.addingTimeInterval(seconds) }

    /// One weekly limit, a day before its reset unless said otherwise.
    func weekly(_ used: Double = 40, resets: TimeInterval = 86_400) -> UsageWindow {
        UsageWindow(durationMinutes: 10080, usedPercent: used, resetsAt: at(resets))
    }

    /// A row read at `seconds`, with numbers only when the read was fine. A saved Claude account unless
    /// said otherwise: the row's id alone says whose it is.
    func row(_ state: UsageState, _ seconds: TimeInterval, of id: String = "claude:app:a__o",
             windows: [UsageWindow]? = nil, kind: UsageAuthentication = .unknown, login: String? = nil,
             names account: String? = nil, mark: String? = nil) -> AccountUsage {
        let provider = UsageProvider.allCases.first { id.hasPrefix($0.rawValue + ":") }!
        var row = AccountUsage(id: id, provider: provider, accountRef: String(id.dropFirst(provider.rawValue.count + 1)),
                               label: "L", plan: nil, windows: windows ?? (state == .ok ? [weekly()] : []), state: state,
                               readAt: at(seconds), toolVersion: nil, authentication: kind, identityKey: login,
                               defaultCLIAccountID: account)
        row.signInMark = mark
        return row
    }

    func merge(_ fresh: AccountUsage, _ previous: AccountUsage?, asked: Bool = false, _ seconds: TimeInterval) -> AccountUsage {
        UsageReadMerge.merged(fresh, onto: previous, asked: asked, now: at(seconds))
    }

    /// How the row's one limit reads; nil when it has none.
    func display(_ usage: AccountUsage, _ seconds: TimeInterval) -> UsagePresentations.UsageWindowDisplay? {
        usage.windows.first.map { UsagePresentations.windowDisplay(usage, $0, now: at(seconds)) }
    }

    // MARK: - Held

    @Test func aFailedReReadLeavesCurrentNumbers() {
        let out = merge(row(.failed(.network), 330), row(.ok, 0), 330)
        #expect(out.state == .ok && out.readAt == at(0) && out.windows == [weekly()])
        #expect(out.attempt == UsageAttempt(at: at(330), state: .failed(.network), asked: false, namedAt: at(330)))
        #expect(out.isHeld && out.namedAt == at(330))
        #expect(out.spokenState(now: at(330)) == .ok && display(out, 330) == .current)
    }

    @Test func mergingTwiceChangesNothing() {
        let failed = row(.failed(.network), 330)
        let once = merge(failed, row(.ok, 0), 330)
        #expect(merge(failed, once, 360) == once)
        let late = row(.failed(.timeout), 690, of: "cursor:cursor", mark: "t")
        let kept = merge(late, row(.ok, 0, of: "cursor:cursor", mark: "t"), 690)
        #expect(kept.showsLastKnown && merge(late, kept, 720) == kept)
    }

    @Test func heldNumbersAreCurrentForTenMinutes() {
        let out = merge(row(.failed(.network), 330), row(.ok, 0), 330)
        #expect(display(out, 600) == .current && out.spokenState(now: at(600)) == .ok)
        #expect(display(out, 601) == .lastKnown && out.spokenState(now: at(601)) == .failed(.network))
    }

    /// The file is written when the slowest tool has answered. The numbers may have stopped being current by then.
    @Test func theSnapshotDoesNotCallOldNumbersARead() {
        let out = merge(row(.failed(.network), 330), row(.ok, 0), 330)
        func written(_ seconds: TimeInterval) -> UsageSnapshot.Account {
            UsageSnapshot(usages: [out], generatedAt: at(seconds), showEmails: false).accounts[0]
        }
        #expect(written(600).state == "ok" && written(600).problem == nil)
        #expect(written(601).state == "failed" && written(601).problem == "network")
        #expect(written(601).readAt == at(0) && written(601).windows.map(\.usedPercent) == [40])
    }

    @Test func aSecondFailureDoesNotShortenIt() {
        let one = merge(row(.failed(.network), 330), row(.ok, 0), 330)
        let two = merge(row(.failed(.timeout), 390), one, 390)
        #expect(display(two, 390) == .current && two.readAt == at(0))
        #expect(two.attempt == UsageAttempt(at: at(390), state: .failed(.timeout), asked: false, namedAt: at(390)))
    }

    @Test func anAnswerReplacesThemAtOnce() {
        let out = merge(row(.notReporting, 330), row(.ok, 0), 330)
        #expect(out.state == .notReporting && out.windows.isEmpty && out.attempt == nil)
        let held = merge(row(.failed(.network), 330), row(.ok, 0), 330)
        #expect(merge(row(.ok, 510), held, 510) == row(.ok, 510))
    }

    @Test(arguments: [UsageState.unavailable(.signInExpired), .failed(.signInRejected), .unavailable(.noSignIn),
                      .unavailable(.cliMissing), .unavailable(.managed)])
    func aSignInAnswerIsNotHeld(state: UsageState) {
        let out = merge(row(state, 330), row(.ok, 0), 330)
        #expect(out.state == state && display(out, 330) == .lastKnown)
        #expect(out.readAt == at(0) && out.attempt?.at == at(330) && !out.isHeld)
    }

    /// Greyed by a sign-in answer, then a read that got none: the row says the latest, and stays grey.
    @Test func greyedNumbersAreNotHeldAgain() {
        let greyed = merge(row(.unavailable(.signInExpired), 120), row(.ok, 0), 120)
        let next = merge(row(.failed(.network), 330), greyed, 330)
        #expect(next.state == .failed(.network) && next.attempt?.at == at(330))
        #expect(display(next, 330) == .lastKnown && next.readAt == at(0))
    }

    @Test(arguments: [UsageState.failed(.accountMismatch), .unavailable(.profileInvalid)])
    func anotherAccountsAnswerClears(state: UsageState) {
        let out = merge(row(state, 330), row(.ok, 0), 330)
        #expect(out.state == state && out.windows.isEmpty && out.attempt == nil)
    }

    @Test func nothingLiveIsNotHeld() {
        let reset = merge(row(.failed(.network), 330), row(.ok, 0, windows: [weekly(resets: 200)]), 330)
        #expect(reset.windows.isEmpty && reset.state == .failed(.network))
        // A clock set back: the earlier read is in the future now.
        #expect(!merge(row(.failed(.network), -100), row(.ok, 0), -100).isHeld)
        #expect(merge(row(.failed(.network), 0), nil, 0) == row(.failed(.network), 0))
    }

    // MARK: - Whose numbers they are

    @Test func anotherRowsNumbersAreNotHeld() {
        let failed = row(.failed(.network), 330, of: "codex:a")
        #expect(merge(failed, row(.ok, 0, of: "codex:b"), 330) == failed)
    }

    @Test func aChangedSignInKindIsNotHeld() {
        let read = row(.ok, 0, of: "codex:a", kind: .subscription, login: "k")
        #expect(merge(row(.failed(.timeout), 330, of: "codex:a", kind: .apiKey, login: "k"), read, 330).windows.isEmpty)
        #expect(merge(row(.failed(.timeout), 330, of: "codex:a", kind: .subscription, login: "k"), read, 330).isHeld)
        #expect(merge(row(.failed(.timeout), 330, of: "codex:a", kind: .subscription, login: "other"), read, 330).windows.isEmpty)
        // A read that names nobody: its kind alone says it is not the subscription's.
        #expect(merge(row(.failed(.timeout), 330, of: "codex:a", kind: .apiKey), read, 330).windows.isEmpty)
    }

    @Test func aChangedMarkIsNotHeld() {
        let id = "cursor:cursor"
        #expect(merge(row(.failed(.network), 330, of: id, mark: "t2"), row(.ok, 0, of: id, mark: "t1"), 330).windows.isEmpty)
        #expect(merge(row(.failed(.network), 330, of: id, mark: "t1"), row(.ok, 0, of: id, mark: "t1"), 330).isHeld)
        // The sign-in could not be read this time: that says nothing about whose it is.
        #expect(merge(row(.failed(.credentialUnreadable), 330, of: id), row(.ok, 0, of: id, mark: "t1"), 330).isHeld)
        // A read the earlier one could not be told from: it said nothing about whose it was.
        #expect(merge(row(.failed(.network), 330, of: id, mark: "t1"), row(.ok, 0, of: id), 330).windows.isEmpty)
    }

    @Test func theSameMarkKeepsLastNumbers() {
        let id = "cursor:cursor"
        let first = merge(row(.failed(.network), 690, of: id, mark: "t"), row(.ok, 0, of: id, mark: "t"), 690)
        #expect(display(first, 690) == .lastKnown && first.readAt == at(0) && first.signInMark == "t")
        let second = merge(row(.failed(.network), 990, of: id, mark: "t"), first, 990)
        #expect(display(second, 990) == .lastKnown && second.readAt == at(0) && second.attempt?.at == at(990))
        // Greyed numbers need proof at every read: one that saw no sign-in ends them.
        #expect(merge(row(.failed(.credentialUnreadable), 990, of: id), first, 990).windows.isEmpty)
        #expect(merge(row(.failed(.network), 990, of: id, mark: "t2"), first, 990).windows.isEmpty)
    }

    /// Only a good Copilot answer names the login; the token says it for the ones that fail.
    @Test func aCopilotFailureIsKnownByItsMark() {
        let id = "copilot:current"
        let read = row(.ok, 0, of: id, kind: .subscription, login: "l", mark: "t")
        #expect(display(merge(row(.failed(.serverError), 690, of: id, mark: "t"), read, 690), 690) == .lastKnown)
        #expect(merge(row(.failed(.serverError), 690, of: id, mark: "t2"), read, 690).windows.isEmpty)
    }

    /// What an API key was billed is not a limit that was left.
    @Test func anAPIKeysNumbersAreNotKept() {
        let key = row(.ok, 0, of: "codex:a", kind: .apiKey, login: "k")
        #expect(merge(row(.failed(.timeout), 690, of: "codex:a", kind: .apiKey, login: "k"), key, 690).windows.isEmpty)
    }

    /// Antigravity's read never sees a sign-in: the numbers stand while they are current, and nothing
    /// says whose they are after that.
    @Test func withoutProofNothingIsKeptPastTenMinutes() {
        let id = "antigravity:current"
        let held = merge(row(.failed(.network), 330, of: id), row(.ok, 0, of: id), 330)
        #expect(display(held, 330) == .current)
        let late = merge(row(.failed(.network), 690, of: id), held, 690)
        #expect(late.state == .failed(.network) && late.windows.isEmpty && late.attempt == nil)
    }

    @Test func theDefaultCLIKeepsTheAccountItNames() {
        func cli(_ state: UsageState, _ seconds: TimeInterval, names: String?) -> AccountUsage {
            row(state, seconds, of: "claude:cli", names: names)
        }
        #expect(merge(cli(.failed(.network), 330, names: "A"), cli(.ok, 0, names: "A"), 330).isHeld)
        #expect(display(merge(cli(.failed(.network), 690, names: "A"), cli(.ok, 0, names: "A"), 690), 690) == .lastKnown)
        // It could not say who it is this time: not another sign-in, and no proof either.
        #expect(display(merge(cli(.failed(.network), 330, names: nil), cli(.ok, 0, names: "A"), 330), 330) == .current)
        #expect(merge(cli(.failed(.network), 690, names: nil), cli(.ok, 0, names: "A"), 690).windows.isEmpty)
        // It named another account, or one where it named none before.
        #expect(merge(cli(.failed(.network), 330, names: "B"), cli(.ok, 0, names: "A"), 330).windows.isEmpty)
        #expect(merge(cli(.failed(.network), 330, names: "A"), cli(.ok, 0, names: nil), 330).windows.isEmpty)
    }

    // MARK: - Every reason

    /// What each reason leaves on a saved Claude account's row, and whether the row says why.
    @Test(arguments: UsageProblem.allCases)
    func whatEachReasonShowsAtEachAge(problem: UsageProblem) {
        let state: UsageState = problem.rule.isQuiet ? .unavailable(problem) : .failed(problem)
        func shown(after seconds: TimeInterval, windows: [UsageWindow]? = nil)
            -> (display: UsagePresentations.UsageWindowDisplay?, saysWhy: Bool) {
            let out = merge(row(state, seconds), row(.ok, 0, windows: windows), seconds)
            return (display(out, seconds), UsageText.reason(for: out, now: at(seconds)) != nil)
        }
        let soon = shown(after: 330), late = shown(after: 660), reset = shown(after: 330, windows: [weekly(resets: 200)])
        let kept: UsagePresentations.UsageWindowDisplay? = problem.rule.keepsLastValue ? .lastKnown : nil
        #expect(soon.display == (problem.rule.holdsValue ? .current : kept) && soon.saysWhy == !problem.rule.holdsValue)
        #expect(late.display == kept && late.saysWhy)
        #expect(reset.display == nil && reset.saysWhy)
    }

    // MARK: - A read the user asked for

    @Test func aReadTheUserAskedForSaysWhyAtOnce() {
        let out = merge(row(.failed(.timeout), 330), row(.ok, 0), asked: true, 330)
        #expect(out.spokenState(now: at(330)) == .failed(.timeout) && display(out, 330) == .current)
        #expect(UsageText.reason(for: out, now: at(330)) == UsageText.reason(.failed(.timeout), provider: .claude))
        #expect(UsageText.reason(for: merge(row(.failed(.timeout), 330), row(.ok, 0), 330), now: at(330)) == nil)
    }

    @Test func askedStaysUntilARealAnswer() {
        let asked = merge(row(.failed(.timeout), 330), row(.ok, 0), asked: true, 330)
        let next = merge(row(.failed(.network), 540), asked, 540)
        #expect(next.spokenState(now: at(540)) == .failed(.network))
        #expect(merge(row(.ok, 560), next, 560).attempt == nil)
    }

    /// One of the held limits has reset: a clock stands in its place, and the row says why no number followed.
    @Test func aResetWhileHeldSaysWhy() {
        let windows = [UsageWindow(durationMinutes: 300, usedPercent: 40, resetsAt: at(400)), weekly(90)]
        let out = merge(row(.failed(.timeout), 330), row(.ok, 0, windows: windows), 330)
        #expect(out.spokenState(now: at(399)) == .ok && out.spokenState(now: at(400)) == .failed(.timeout))
        #expect(out.isHeld && UsagePresentations.windowDisplay(out, out.windows[1], now: at(400)) == .current)
        // The Guide says it once: the reason, not that a refresh is needed as well; the limit still read keeps its line.
        let lines = UsageAttention.lines([out], label: { _ in "Work" }, warnAt: 80, now: at(400))
        #expect(lines.map(\.id) == ["claude:app:a__o/state", UsagePriority.key(out, out.windows[1])])
        let unread = row(.ok, 0, windows: windows)
        #expect(UsageAttention.lines([unread], label: { _ in "Work" }, warnAt: 80, now: at(400)).map(\.id)
            == unread.windows.map { UsagePriority.key(unread, $0) })
    }

    // MARK: - The details' line

    /// Why it failed is in this line only while the row itself does not say it.
    @Test func theDetailsSayWhenTheLastTryWasAndWhyItFailed() throws {
        func time(_ seconds: TimeInterval) -> String { UsageText.readTime(at(seconds), now: at(330), language: .en) }
        let held = merge(row(.failed(.network), 330), row(.ok, 0), 330)
        let times = L10n.string(.usageLastTry, language: .en, [time(0), time(330)])
        #expect(UsageText.lastTry(held, now: at(330), language: .en)
            == times + " · " + (try #require(UsageText.reason(.failed(.network), provider: .claude))))
        #expect(UsageText.lastTry(held, now: at(660), language: .en) == times)
        let asked = merge(row(.failed(.network), 330), row(.ok, 0), asked: true, 330)
        #expect(UsageText.lastTry(asked, now: at(330), language: .en) == times)
        let greyed = merge(row(.unavailable(.noSignIn), 330), row(.ok, 0), 330)
        #expect(UsageText.lastTry(greyed, now: at(330), language: .en) == times)
        #expect(UsageText.lastTry(row(.ok, 0), now: at(330), language: .en) == nil)
        #expect(UsageText.lastTry(row(.failed(.network), 330), now: at(330), language: .en) == nil)
    }
}

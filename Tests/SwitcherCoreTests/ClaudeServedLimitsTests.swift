import Foundation
import Testing
@testable import SwitcherCore

@Suite("A Claude answer that only repeats an earlier one")
struct ClaudeServedLimitsTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func repeats(_ served: ClaudeServedLimits, _ delivery: ClaudeUsageLimits.Delivery, at seconds: TimeInterval,
                         windows: Bool = true, row: String = "claude:cli", version: String? = "2.1.332",
                         login: String? = "A") -> Bool {
        served.isReplay(delivery, hasWindows: windows, row: row, toolVersion: version, login: login,
                        now: start.addingTimeInterval(seconds))
    }

    /// Limits received at the start.
    private func received() -> ClaudeServedLimits {
        let served = ClaudeServedLimits()
        #expect(!repeats(served, .delivered, at: 0))
        return served
    }

    /// A server that never sends the list leaves it out of good answers too.
    @Test func aRowThatNeverGotAListIsNotJudged() {
        #expect(!repeats(ClaudeServedLimits(), .withheld, at: 0))
    }

    @Test func numbersWithoutTheListAreAnEarlierAnswerForAnHour() {
        let served = received()
        #expect(repeats(served, .withheld, at: 300) && repeats(served, .withheld, at: 3_900))
        #expect(!repeats(served, .withheld, at: 3_901))
        // The CLI sends no report at all: nothing to tell by.
        #expect(!repeats(served, .noReport, at: 300))
        // Received again: counted from there.
        #expect(!repeats(served, .delivered, at: 600) && repeats(served, .withheld, at: 4_400))
    }

    /// The CLI keeps one earlier reply and only for the account it is of: numbers of someone else are new ones.
    @Test func anotherAccountsNumbersAreNotAnEarlierAnswer() {
        let served = received()
        #expect(!repeats(served, .withheld, at: 300, login: "B"))
        // Who it is could not be asked this time: it may be the same account.
        #expect(repeats(served, .withheld, at: 300, login: nil) && repeats(served, .withheld, at: 300))
    }

    /// Past that hour the CLI prints no limit at all, as it does for an account that has none.
    @Test func anAnswerWithoutLimitsNeedsTheSameSignIn() {
        let served = received()
        #expect(repeats(served, .withheld, at: 4_000, windows: false))
        #expect(!repeats(served, .withheld, at: 4_000, windows: false, login: "B"))
        #expect(!repeats(served, .withheld, at: 4_000, windows: false, login: nil))
        #expect(repeats(served, .withheld, at: 86_400, windows: false))
        #expect(!repeats(served, .withheld, at: 86_401, windows: false))
        // No saved account to ask about, then or now: it may be anyone, one without limits too.
        let unasked = ClaudeServedLimits()
        #expect(!repeats(unasked, .delivered, at: 0, login: nil))
        #expect(!repeats(unasked, .withheld, at: 4_000, windows: false, login: nil))
    }

    @Test func anotherCLIOrAnotherRowIsNotJudged() {
        let served = received()
        #expect(!repeats(served, .withheld, at: 300, version: "2.1.333"))
        #expect(!repeats(served, .withheld, at: 300, row: "claude:app:b"))
    }
}

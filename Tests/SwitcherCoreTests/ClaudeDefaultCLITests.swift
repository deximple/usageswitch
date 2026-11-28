import Foundation
import Testing
@testable import SwitcherCore

@Suite("The default Claude CLI sign-in is one of the saved accounts, or a row of its own")
struct ClaudeDefaultCLITests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let accounts = [
        ClaudeDefaultCLI.Account(id: "u1__o1", orgUuid: "o1", email: "work@example.com"),
        ClaudeDefaultCLI.Account(id: "u2__o2", orgUuid: "o2", email: "home@example.com"),
        ClaudeDefaultCLI.Account(id: "u3__o3", orgUuid: "o3", email: nil),
    ]

    private func window(_ used: Double) -> UsageWindow {
        UsageWindow(durationMinutes: 300, usedPercent: used, resetsAt: now.addingTimeInterval(3600))
    }

    private func cli(_ state: UsageState = .ok, windows: [UsageWindow]? = nil) -> AccountUsage {
        AccountUsage(id: "claude:cli", provider: .claude, accountRef: "cli", label: "CLI sign-in", plan: nil,
                     windows: windows ?? (state == .ok ? [window(40)] : []), state: state, readAt: now,
                     toolVersion: "2.1.0")
    }

    private func profile(_ account: String, _ state: UsageState = .ok) -> AccountUsage {
        AccountUsage(id: "claude:app:\(account)", provider: .claude, accountRef: "app:\(account)",
                     label: "Claude profile", plan: nil, windows: state == .ok ? [window(40)] : [],
                     state: state, readAt: now, toolVersion: "2.1.0")
    }

    // MARK: - Which saved account the CLI is signed in as

    @Test func theOrganizationAndTheEmailBothHaveToMatch() {
        let login = ClaudeDefaultCLI.Login(orgID: "o1", email: "work@example.com")
        #expect(ClaudeDefaultCLI.accountID(of: login, among: accounts) == "u1__o1")
        // The same email in another organization is another account.
        #expect(ClaudeDefaultCLI.accountID(of: .init(orgID: "o9", email: "work@example.com"), among: accounts) == nil)
        // The same organization under another email is another account.
        #expect(ClaudeDefaultCLI.accountID(of: .init(orgID: "o1", email: "boss@example.com"), among: accounts) == nil)
    }

    @Test func emailCaseDoesNotTellAccountsApart() {
        let login = ClaudeDefaultCLI.Login(orgID: "o2", email: "Home@Example.COM")
        #expect(ClaudeDefaultCLI.accountID(of: login, among: accounts) == "u2__o2")
    }

    /// The CLI is asked before and after its limits are read. A sign-in that changed in between
    /// would put one account's limits on another account's row, so then it is no one's.
    @Test func theCLIHasToBeTheSameAccountBeforeAndAfterTheRead() {
        let work = ClaudeDefaultCLI.Login(orgID: "o1", email: "work@example.com")
        let home = ClaudeDefaultCLI.Login(orgID: "o2", email: "home@example.com")
        #expect(ClaudeDefaultCLI.accountID(before: work, after: work, among: accounts) == "u1__o1")
        #expect(ClaudeDefaultCLI.accountID(before: work, after: home, among: accounts) == nil)
        #expect(ClaudeDefaultCLI.accountID(before: nil, after: work, among: accounts) == nil)
        #expect(ClaudeDefaultCLI.accountID(before: work, after: nil, among: accounts) == nil)
        // The same account both times, however the CLI spelled the email.
        #expect(ClaudeDefaultCLI.accountID(before: work, after: .init(orgID: "o1", email: "Work@Example.com"),
                                           among: accounts) == "u1__o1")
    }

    /// Nothing is linked on a guess: no sign-in, an account without an email, an empty field.
    @Test func withoutBothFieldsNothingIsLinked() {
        #expect(ClaudeDefaultCLI.accountID(of: nil, among: accounts) == nil)
        #expect(ClaudeDefaultCLI.accountID(of: .init(orgID: "o3", email: "x@example.com"), among: accounts) == nil)
        #expect(ClaudeDefaultCLI.accountID(of: .init(orgID: "", email: "work@example.com"), among: accounts) == nil)
        #expect(ClaudeDefaultCLI.accountID(of: .init(orgID: "o1", email: ""), among: accounts) == nil)
    }

    /// Two saved entries the answer fits equally are two candidates, and choosing one is a guess.
    @Test func anAnswerThatFitsTwoSavedAccountsIsNoOnes() {
        let twice = accounts + [ClaudeDefaultCLI.Account(id: "u9__o1", orgUuid: "o1", email: "WORK@example.com")]
        let login = ClaudeDefaultCLI.Login(orgID: "o1", email: "work@example.com")
        #expect(ClaudeDefaultCLI.accountID(of: login, among: twice) == nil)
        #expect(ClaudeDefaultCLI.accountID(before: login, after: login, among: twice) == nil)
        // The other accounts are told apart as before.
        #expect(ClaudeDefaultCLI.accountID(of: .init(orgID: "o2", email: "home@example.com"), among: twice) == "u2__o2")
    }

    // MARK: - The mark changes nothing else, and a copy keeps it

    /// Saying whose sign-in the CLI is leaves the reading itself as it was read: the same id, so
    /// pins, alerts and the menu bar choice that hold on to it still do.
    @Test func theMarkLeavesTheReadingAsItWasRead() {
        let read = cli()
        let marked = read.confirmedDefaultCLI(of: "u1__o1")
        #expect(marked.defaultCLIAccountID == "u1__o1")
        #expect(marked.id == read.id)
        #expect(marked.accountRef == read.accountRef)
        #expect(marked.windows == read.windows)
        #expect(marked.state == read.state)
        #expect(marked.readAt == read.readAt)
    }

    @Test func aFailedReReadKeepsTheAccountWithItsLastWindows() {
        let previous = profile("u1__o1").confirmedDefaultCLI(of: "u1__o1")
        let failed = AccountUsage(id: previous.id, provider: .claude, accountRef: previous.accountRef,
                                  label: previous.label, plan: nil, windows: [], state: .failed(.timeout),
                                  readAt: now.addingTimeInterval(60), toolVersion: nil,
                                  defaultCLIAccountID: "u1__o1")
        let kept = failed.retainingWindows(from: previous, now: now.addingTimeInterval(60))
        #expect(!kept.windows.isEmpty)
        #expect(kept.defaultCLIAccountID == "u1__o1")
    }
}

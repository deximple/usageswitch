import Foundation
import Testing
@testable import SwitcherCore

@Suite("What an account row says about its sign-in")
struct UsageStandingTests {
    private func presentation(login: UsageAccountPresentation.Login, active: Bool) -> UsageAccountPresentation {
        let usage = AccountUsage(id: "claude:app:a", provider: .claude, accountRef: "app:a", label: "Work",
                                 plan: nil, windows: [], state: .notReporting,
                                 readAt: Date(timeIntervalSince1970: 0), toolVersion: nil)
        return UsageAccountPresentation(usage: usage, name: "Work", email: "work@example.com",
                                        environment: .app, login: login, badgeActive: active, owner: .claude("a"))
    }

    /// The ordinary case — a saved account that is fine — says nothing. Only what differs is marked.
    @Test func aSavedAccountThatIsFineSaysNothing() {
        for login in [UsageAccountPresentation.Login.saved, .verified, .unknown] {
            #expect(presentation(login: login, active: false).standing(among: 3) == nil)
        }
    }

    @Test func theAccountSignedInRightNowIsInUse() {
        for login in [UsageAccountPresentation.Login.saved, .verified, .unknown] {
            #expect(presentation(login: login, active: true).standing(among: 3) == .inUse)
        }
    }

    /// What the user has to do comes first: an account that must be signed in again says so even
    /// with its window open.
    @Test func aSignInThatMustBeRenewedComesBeforeAnOpenWindow() {
        #expect(presentation(login: .requiresSignIn, active: false).standing(among: 3) == .needsSignIn)
        #expect(presentation(login: .requiresSignIn, active: true).standing(among: 3) == .needsSignIn)
    }

    /// The one exception. The CLI answered as this account, so the limits on the row are the
    /// CLI's and the chip is the only thing that says so; the saved app sign-in that has to be
    /// renewed is said in the account's own tab.
    @Test func theAccountTheCLIAnsweredAsIsInUseEvenWithASavedSignInToRenew() {
        #expect(saved(in: [.cli], login: .requiresSignIn).standing(among: 3) == .inUse)
        #expect(saved(in: [.app, .cli], login: .requiresSignIn).standing(among: 3) == .inUse)
        // With no other account there is nothing to tell it from, and the sign-in is still said.
        #expect(saved(in: [.cli], login: .requiresSignIn).standing(among: 1) == .needsSignIn)
    }

    // MARK: - The word on the chip

    private func saved(in places: [UsageAccountPresentation.Environment],
                       login: UsageAccountPresentation.Login = .saved) -> UsageAccountPresentation {
        let usage = AccountUsage(id: "claude:cli", provider: .claude, accountRef: "cli", label: "CLI sign-in",
                                 plan: nil, windows: [], state: .ok, readAt: Date(timeIntervalSince1970: 0),
                                 toolVersion: nil)
        return UsageAccountPresentation(usage: usage, name: "Work", email: "work@example.com", environment: .app,
                                        login: login, badgeActive: !places.isEmpty, owner: .claude("a"),
                                        currentEnvironments: places)
    }

    /// A saved Claude account says where it is in use: the app, the CLI, or both.
    @Test func aSavedClaudeAccountSaysWhereItIsInUse() {
        #expect(saved(in: [.cli]).standingLabel(.inUse, language: .en) == "In use · CLI")
        #expect(saved(in: [.app]).standingLabel(.inUse, language: .en) == "In use · App")
        #expect(saved(in: [.app, .cli]).standingLabel(.inUse, language: .en) == "In use · App, CLI")
        #expect(saved(in: [.cli]).standingLabel(.inUse, language: .ko) == "사용 중 · CLI")
    }

    /// The same words the Claude and Codex tabs use for the same facts.
    @Test func theOtherRowsUseTheTabsOwnWords() {
        let usage = AccountUsage(id: "codex:p", provider: .codex, accountRef: "p", label: "p", plan: nil,
                                 windows: [], state: .ok, readAt: Date(timeIntervalSince1970: 0), toolVersion: nil)
        let open = UsageAccountPresentation(usage: usage, name: "p", email: nil, environment: .app,
                                            login: .saved, badgeActive: true, owner: .codex("p"))
        #expect(open.standingLabel(.inUse, language: .en) == L10n.string(.codexStateRunning, language: .en))
        // The default CLI row that is no saved account: its name already says CLI.
        #expect(presentation(login: .verified, active: true).standingLabel(.needsSignIn, language: .en)
                == L10n.string(.usageLockRequired, language: .en))
        let anonymous = UsageAccountPresentation(
            usage: AccountUsage(id: "claude:cli", provider: .claude, accountRef: "cli", label: "CLI sign-in",
                                plan: nil, windows: [], state: .ok, readAt: Date(timeIntervalSince1970: 0),
                                toolVersion: nil),
            name: "CLI sign-in", email: nil, environment: .cli, login: .verified, badgeActive: true, owner: nil)
        #expect(anonymous.standingLabel(.inUse, language: .en) == L10n.string(.uiStateActive, language: .en))
    }

    /// "Which of these is the one in use?" is not a question where there is only one.
    @Test func aProvidersOnlyAccountIsNotMarkedInUse() {
        #expect(presentation(login: .verified, active: true).standing(among: 1) == nil)
        // An exception is still said.
        #expect(presentation(login: .requiresSignIn, active: false).standing(among: 1) == .needsSignIn)
    }
}

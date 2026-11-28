import Foundation
import Testing
@testable import SwitcherCore

@Suite("The usage list is decided as a value before anything draws it")
struct UsageBoardTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func window(used: Double, weekly: Bool = false, scope: String? = nil) -> UsageWindow {
        UsageWindow(scope: scope, durationMinutes: weekly ? 10080 : 300, usedPercent: used,
                    resetsAt: now.addingTimeInterval(3600))
    }

    private func usage(_ provider: UsageProvider, _ ref: String, windows: [UsageWindow] = [],
                       state: UsageState = .ok, plan: String? = nil,
                       authentication: UsageAuthentication = .unknown,
                       resetCredits: UsageResetCredits? = nil) -> AccountUsage {
        AccountUsage(id: "\(provider.rawValue):\(ref)", provider: provider, accountRef: ref, label: ref,
                     plan: plan, windows: windows, state: state, readAt: now, toolVersion: nil,
                     authentication: authentication, resetCredits: resetCredits)
    }

    private func account(_ usage: AccountUsage, name: String = "Work", email: String? = nil,
                         environment: UsageAccountPresentation.Environment? = .cli,
                         login: UsageAccountPresentation.Login = .saved, active: Bool = false,
                         owner: UsageAccountPresentation.Owner? = nil) -> UsageAccountPresentation {
        UsageAccountPresentation(usage: usage, name: name, email: email, environment: environment,
                                 login: login, badgeActive: active, owner: owner)
    }

    private func board(_ accounts: [UsageAccountPresentation], readings: [AccountUsage]? = nil,
                       refreshing: Bool = false, bound: Set<String> = [], codexInstalled: Bool = true,
                       enabled: Set<UsageProvider> = [], showEmails: Bool = true,
                       compact: Bool = true) -> UsageBoard {
        UsageBoard(accounts: accounts, readings: readings ?? accounts.map(\.usage), refreshing: refreshing,
                   boundClaudeAccountIDs: bound, codexInstalled: codexInstalled, enabledProviders: enabled,
                   showEmails: showEmails, compact: compact, now: now)
    }

    private func only(_ board: UsageBoard) throws -> UsageBoardAccount {
        try #require(board.providers.first?.accounts.first)
    }

    // MARK: - Providers

    /// The list is grouped by tool in one fixed order, whatever order the accounts arrive in, and a
    /// tool with no account has no heading.
    @Test func providersStandInTheirFixedOrderEachWithItsAccounts() {
        let made = board([
            account(usage(.cursor, "cursor")),
            account(usage(.codex, "b"), name: "Side"),
            account(usage(.claude, "cli")),
            account(usage(.codex, "a")),
        ])
        #expect(made.providers.map(\.provider) == [.claude, .codex, .cursor])
        #expect(made.providers[1].accounts.map(\.name) == ["Side", "Work"])
        #expect(made.providers.allSatisfy { $0.note == nil })
    }

    // MARK: - The name line

    /// The name follows the masking policy; the address has a line of its own only when it is not
    /// already the name.
    @Test func theNameLineShowsTheAddressOnlyWhenItIsNotTheName() throws {
        let named = try only(board([account(usage(.codex, "a"), email: "work@example.com")]))
        #expect(named.name == "Work")
        #expect(named.email == "work@example.com")

        let masked = try only(board([account(usage(.codex, "a"), email: "work@example.com")], showEmails: false))
        #expect(masked.email == Privacy.maskEmails(in: "work@example.com"))
        #expect(masked.email != "work@example.com")

        let addressAsName = account(usage(.codex, "a"), name: "work@example.com", email: "work@example.com")
        #expect(try only(board([addressAsName])).email == nil)
        #expect(try only(board([addressAsName], showEmails: false)).name == Privacy.maskEmails(in: "work@example.com"))
    }

    @Test func thePlanIsATagAndAnAPIKeyAccountSaysAPI() throws {
        #expect(try only(board([account(usage(.codex, "a", plan: "plus"))])).plan == "Plus")
        #expect(try only(board([account(usage(.codex, "a", plan: "plus", authentication: .apiKey))])).plan == "API")
        #expect(try only(board([account(usage(.codex, "a"))])).plan == nil)
    }

    /// VoiceOver hears the tool and the account before anything on the row.
    @Test func theSpokenNameNamesTheToolAndTheAccount() throws {
        #expect(try only(board([account(usage(.codex, "a"))])).spokenName == "Codex, Work")
    }

    // MARK: - What the row says about its sign-in

    /// In use is told only where there is another account to tell it from: the count is the tool's own.
    @Test func inUseIsSaidAmongTheToolsOwnAccounts() throws {
        let active = account(usage(.codex, "a"), active: true, owner: .codex("a"))
        #expect(try only(board([active, account(usage(.claude, "cli"))])).standing == nil)

        let two = board([active, account(usage(.codex, "b"), name: "Side")])
        let first = try #require(two.providers.first?.accounts.first)
        #expect(first.standing == .inUse)
        #expect(first.standingLabel == active.standingLabel(.inUse, language: L10n.language))
        #expect(first.standingHelp == nil)
        #expect(two.providers.first?.accounts.last?.standing == nil)
    }

    /// A sign-in to renew says where to renew it: a Codex account in its own tab, not Claude's.
    @Test func aSignInToRenewSaysWhereToRenewIt() throws {
        let codex = try only(board([account(usage(.codex, "a"), login: .requiresSignIn, owner: .codex("a"))]))
        #expect(codex.standing == .needsSignIn)
        #expect(codex.standingLabel == L10n.t(.usageLockRequired))
        #expect(codex.standingHelp == L10n.t(.usageLockRequiredHelpCodex))

        let claude = try only(board([account(usage(.claude, "app:a", state: .notReporting), environment: .app,
                                             login: .requiresSignIn, owner: .claude("a"))], bound: ["a"]))
        #expect(claude.standingHelp == L10n.t(.usageLockRequiredHelp, L10n.t(.uiRelogin)))
    }

    // MARK: - An account nothing reads

    /// A saved Claude account with no CLI profile connected reports nothing. The tool says why once,
    /// under its accounts; the row does not repeat it, and does not add "not reporting" either.
    @Test func anUnlinkedAccountIsExplainedOnceForTheTool() throws {
        let unlinked = account(usage(.claude, "app:a", state: .notReporting), environment: .app, owner: .claude("a"))
        let linked = account(usage(.claude, "app:b", state: .notReporting), name: "Side", environment: .app,
                             owner: .claude("b"))
        let made = board([unlinked, linked], bound: ["b"])
        let provider = try #require(made.providers.first)
        #expect(provider.note == L10n.t(.usageNotLinkedGroup))

        let first = provider.accounts[0], second = provider.accounts[1]
        #expect(first.unlinked)
        #expect(first.closing == nil)
        #expect(first.detailsHint == L10n.t(.usageNotLinkedGroup))
        // The connected one has a reason of its own and no hint about connecting.
        #expect(!second.unlinked)
        #expect(second.closing == .note(L10n.t(.usageReasonNotReporting), failure: false))
        #expect(second.detailsHint == nil)
    }

    /// An unlinked account whose saved sign-in failed still says so: only the expected silence is dropped.
    @Test func anUnlinkedAccountStillSaysAFailure() throws {
        let failed = usage(.claude, "app:a", state: .failed(.timeout))
        let row = try only(board([account(failed, environment: .app, owner: .claude("a"))]))
        #expect(row.unlinked)
        #expect(row.closing == .note(try #require(UsageText.reason(for: failed)), failure: true))
    }

    // MARK: - What stands under the limits

    /// A registered account whose first reading is on its way says so instead of "not reporting".
    @Test func anAccountAwaitingItsFirstReadSaysRefreshing() throws {
        let home = account(usage(.codex, "a", state: .notReporting), owner: .codex("a"))
        #expect(try only(board([home], readings: [], refreshing: true)).closing
            == .note(L10n.t(.usageRefreshing), failure: false))
        #expect(try only(board([home], readings: [], refreshing: false)).closing
            == .note(L10n.t(.usageReasonNotReporting), failure: false))

        let claude = account(usage(.claude, "app:a", state: .notReporting), environment: .app, owner: .claude("a"))
        #expect(try only(board([claude], readings: [], refreshing: true, bound: ["a"])).closing
            == .note(L10n.t(.usageRefreshing), failure: false))
    }

    /// A tool that is installed but not yet allowed offers the connection, not a reason.
    @Test func aToolNotYetConnectedOffersTheConnection() throws {
        let waiting = account(usage(.cursor, "cursor", state: .unavailable(.connectionRequired)))
        #expect(try only(board([waiting])).closing == .connect)
        // Once allowed, the same state is a reason like any other.
        let allowed = try only(board([waiting], enabled: [.cursor]))
        #expect(allowed.closing == .note(try #require(UsageText.reason(for: waiting.usage)), failure: false))
    }

    @Test func aFailedReadingSaysItsReasonAsAFailure() throws {
        let failed = usage(.codex, "a", windows: [window(used: 40)], state: .failed(.timeout))
        #expect(try only(board([account(failed)])).closing
            == .note(try #require(UsageText.reason(for: failed)), failure: true))
        #expect(try only(board([account(usage(.codex, "a", windows: [window(used: 40)]))])).closing == nil)
    }

    @Test func resetTicketsStandUnderTheLimits() throws {
        let credits = UsageResetCredits(available: 2, expiries: [now.addingTimeInterval(18 * 86_400)])
        let reading = usage(.codex, "a", windows: [window(used: 40)], resetCredits: credits)
        #expect(try only(board([account(reading)])).resetCredits == UsageText.resetCreditsLine(reading, now: now))
        #expect(try only(board([account(usage(.codex, "a"))])).resetCredits == nil)
    }

    // MARK: - The limits

    /// The menu shows three limits and says how many more there are; a model's limits stand under
    /// the model's name. The main window shows every limit, with nothing folded.
    @Test func theMenuFoldsLimitsBeyondThreeAndTheWindowShowsAll() throws {
        let windows = [
            window(used: 10), window(used: 20, weekly: true),
            window(used: 50, scope: "opus"), window(used: 60, weekly: true, scope: "opus"),
            window(used: 5, scope: "sonnet"),
        ]
        let reading = usage(.claude, "cli", windows: windows)

        let menu = try only(board([account(reading)]))
        let shown = UsagePresentations.compactWindows(reading, now: now)
        #expect(menu.limits.flatMap(\.rows).map(\.window) == shown)
        #expect(menu.limits.map(\.caption) == UsageText.menuGroups(shown, among: windows).map(\.caption))
        #expect(menu.moreLimits == 2)
        // The same limit keeps its id from one reading to the next.
        #expect(menu.limits.flatMap(\.rows) == UsageText.menuGroups(shown, among: windows).flatMap {
            UsageRowIdentity.rows($0.windows, among: windows)
        })

        let wide = try only(board([account(reading)], compact: false))
        #expect(wide.limits.count == 1)
        #expect(wide.limits.first?.caption == nil)
        #expect(wide.limits.flatMap(\.rows) == UsageRowIdentity.rows(windows, among: windows))
        #expect(wide.moreLimits == 0)
    }

    /// In the main window every limit is a row of its own. The group that holds them is the same
    /// group whatever its first row is, so the other rows are not rebuilt when that one changes.
    @Test func theWindowsLimitGroupIsTheSameGroupWhateverItsFirstRowIs() throws {
        let session = window(used: 10), week = window(used: 20, weekly: true)
        let both = try only(board([account(usage(.codex, "a", windows: [session, week]))], compact: false))
        let weekOnly = try only(board([account(usage(.codex, "a", windows: [week]))], compact: false))
        #expect(both.limits.first?.id == weekOnly.limits.first?.id)
    }

    @Test func anAccountWithNoLimitsHasNoLimitGroups() throws {
        #expect(try only(board([account(usage(.codex, "a"))])).limits.isEmpty)
        #expect(try only(board([account(usage(.codex, "a"))], compact: false)).limits.isEmpty)
    }
}

import Foundation
import Testing
@testable import SwitcherCore

private let hour: TimeInterval = 3600
private let day: TimeInterval = 86_400

@Suite("The menu's list holds what a glance needs and nothing more")
struct UsageGlanceTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func window(used: Double, weekly: Bool = false, scope: String? = nil,
                        resetsIn: TimeInterval? = nil) -> UsageWindow {
        UsageWindow(scope: scope, durationMinutes: weekly ? 10_080 : 300, usedPercent: used,
                    resetsAt: now.addingTimeInterval(resetsIn ?? (weekly ? 4 * day : 4.5 * hour)))
    }

    private func usage(_ provider: UsageProvider, _ ref: String, windows: [UsageWindow] = [],
                       state: UsageState = .ok, authentication: UsageAuthentication = .unknown) -> AccountUsage {
        AccountUsage(id: "\(provider.rawValue):\(ref)", provider: provider, accountRef: ref, label: ref,
                     plan: "plus", windows: windows, state: state, readAt: now, toolVersion: nil,
                     authentication: authentication)
    }

    private func account(_ usage: AccountUsage, name: String = "Work",
                         environment: UsageAccountPresentation.Environment? = .cli,
                         login: UsageAccountPresentation.Login = .saved, active: Bool = false,
                         owner: UsageAccountPresentation.Owner? = nil) -> UsageAccountPresentation {
        UsageAccountPresentation(usage: usage, name: name, email: "work@example.com", environment: environment,
                                 login: login, badgeActive: active, owner: owner)
    }

    private func saved(_ id: String, name: String, active: Bool = false,
                       login: UsageAccountPresentation.Login = .saved,
                       windows: [UsageWindow] = []) -> UsageAccountPresentation {
        account(usage(.claude, "app:\(id)", windows: windows, state: windows.isEmpty ? .notReporting : .ok),
                name: name, environment: .app, login: login, active: active, owner: .claude(id))
    }

    private func glance(_ accounts: [UsageAccountPresentation], bound: Set<String> = [],
                        enabled: Set<UsageProvider> = [], pace: [String: UsagePace.Reading] = [:],
                        pins: Set<String> = []) -> UsageGlance {
        let board = UsageBoard(accounts: accounts, readings: accounts.map(\.usage), refreshing: false,
                               boundClaudeAccountIDs: bound, codexInstalled: true, enabledProviders: enabled,
                               showEmails: true, now: now)
        return UsageGlance(board, pace: pace, pins: pins, held: { _, _ in nil }, warnAt: 80, now: now)
    }

    private func key(_ usage: AccountUsage, _ window: UsageWindow) -> String { UsagePriority.key(usage, window) }

    // MARK: - Which lines there are

    /// A tool with one account has no account line: its limits stand under the tool's own line.
    @Test func aToolWithOneAccountHasNoAccountLine() throws {
        let made = glance([account(usage(.cursor, "cursor", windows: [window(used: 30)]))])
        let tool = try #require(made.providers.first)
        #expect(!tool.showsAccountLines)
        #expect(tool.accounts.count == 1)
        #expect(tool.accounts[0].groups.flatMap(\.limits).count == 1)
        #expect(tool.foldedUnlinked == 0)
    }

    @Test func accountsOfAToolWithSeveralEachHaveALine() throws {
        let made = glance([account(usage(.codex, "a")), account(usage(.codex, "b"), name: "Side")])
        let tool = try #require(made.providers.first)
        #expect(tool.showsAccountLines)
        #expect(tool.accounts.map(\.name) == ["Work", "Side"])
    }

    // MARK: - The mark and the word

    /// The account in use has the dot and nothing else to say; the legend names the dot only then.
    @Test func theAccountInUseHasTheDotAndTheLegendNamesIt() throws {
        let made = glance([account(usage(.codex, "a", windows: [window(used: 30)]), active: true),
                           account(usage(.codex, "b", windows: [window(used: 30)]), name: "Side")])
        let accounts = try #require(made.providers.first?.accounts)
        #expect(accounts[0].mark == .inUse)
        #expect(accounts[0].word == nil)
        #expect(accounts[1].mark == nil)
        #expect(made.showsInUseLegend)
        #expect(!glance([account(usage(.codex, "a"))]).showsInUseLegend)
        // A tool's only account has no dot — there is nothing to tell it from — so no legend either.
        #expect(!glance([account(usage(.codex, "a", windows: [window(used: 30)]), active: true)]).showsInUseLegend)
    }

    /// A sign-in to renew is said on the line, stressed, with the attention mark where the dot
    /// stands. The line already says why there are no limits, so "not reporting" is not added.
    @Test func aSignInToRenewIsSaidOnTheLine() throws {
        let made = glance([account(usage(.codex, "a", state: .notReporting), login: .requiresSignIn, owner: .codex("a")),
                           account(usage(.codex, "b"), name: "Side")])
        let line = try #require(made.providers.first?.accounts.first)
        #expect(line.mark == .attention)
        #expect(line.word == UsageGlance.Word(kind: .needsSignIn, text: L10n.t(.usageLockRequired), stressed: true))
        #expect(line.wordHelp == L10n.t(.usageLockRequiredHelpCodex))
        #expect(line.closing == nil)
    }

    /// An account billed by API key has no limits to read: the line says so in a word.
    @Test func anAPIKeyAccountSaysItIsBilledByTheAPI() throws {
        let made = glance([account(usage(.codex, "a", state: .notReporting, authentication: .apiKey)),
                           account(usage(.codex, "b", state: .notReporting), name: "Side")])
        let line = try #require(made.providers.first?.accounts.first)
        #expect(line.word == UsageGlance.Word(kind: .apiBilling, text: L10n.t(.usageAPIBilled), stressed: false))
        #expect(line.closing == nil)
        // An account with nothing to say about itself keeps its reason.
        #expect(made.providers.first?.accounts.last?.closing != nil)
    }

    // MARK: - Accounts nothing reads

    /// Saved accounts with no CLI profile connected have nothing to show: they fold into one line.
    /// The one in use is never folded — it says it is not connected.
    @Test func unlinkedAccountsFoldIntoOneLineExceptTheOneInUse() throws {
        let made = glance([saved("a", name: "Personal", windows: [window(used: 30)]),
                           saved("b", name: "Work", active: true), saved("c", name: "Side"), saved("d", name: "Old")],
                          bound: ["a"])
        let tool = try #require(made.providers.first)
        #expect(tool.accounts.map(\.name) == ["Personal", "Work"])
        #expect(tool.foldedUnlinked == 2)
        #expect(tool.accounts[1].mark == .inUse)
        #expect(tool.accounts[1].word == UsageGlance.Word(kind: .notLinked, text: L10n.t(.usageNotLinkedWord), stressed: false))
        #expect(tool.accounts[1].closing == nil)
        #expect(tool.showsAccountLines)
    }

    /// A line is not spent on hiding one line: a single unlinked account stays, saying what it is.
    @Test func aSingleUnlinkedAccountIsNotFolded() throws {
        let made = glance([saved("a", name: "Personal", windows: [window(used: 30)]), saved("c", name: "Side")],
                          bound: ["a"])
        let tool = try #require(made.providers.first)
        #expect(tool.foldedUnlinked == 0)
        #expect(tool.accounts.map(\.name) == ["Personal", "Side"])
        #expect(tool.accounts[1].word?.kind == .notLinked)
        // The tool's one note about connecting a profile is not drawn in the menu: the line that
        // says "not connected" says what to do about it where the pointer or VoiceOver asks.
        #expect(tool.accounts[1].wordHelp == L10n.t(.usageNotLinkedGroup))
    }

    /// Only an account with nothing to say is folded: one that failed keeps its line and its reason.
    @Test func anUnlinkedAccountWithSomethingToSayIsNotFolded() throws {
        let failed = account(usage(.claude, "app:c", state: .failed(.timeout)), name: "Side", environment: .app,
                             owner: .claude("c"))
        let made = glance([saved("a", name: "Personal", windows: [window(used: 30)]), failed,
                           saved("d", name: "Old"), saved("e", name: "Older")], bound: ["a"])
        let tool = try #require(made.providers.first)
        #expect(tool.accounts.map(\.name) == ["Personal", "Side"])
        #expect(tool.foldedUnlinked == 2)
        #expect(tool.accounts[1].closing != nil)
    }

    /// Something to do is not folded away: an unlinked account that must sign in again keeps its line.
    @Test func anUnlinkedAccountThatMustSignInIsNotFolded() throws {
        let made = glance([saved("a", name: "Personal", windows: [window(used: 30)]),
                           saved("b", name: "Work", login: .requiresSignIn), saved("c", name: "Side"),
                           saved("d", name: "Old")], bound: ["a"])
        let tool = try #require(made.providers.first)
        #expect(tool.accounts.map(\.name) == ["Personal", "Work"])
        #expect(tool.accounts[1].word?.kind == .needsSignIn)
        #expect(tool.foldedUnlinked == 2)
    }

    // MARK: - The limits

    /// The same limit is in the same place down the list, whatever order a tool reports its
    /// limits in: the plan's own first, then each model's, the shorter before the longer.
    @Test func limitsStandInOneOrderWhateverOrderTheyAreReportedIn() throws {
        let windows = [window(used: 20, weekly: true, scope: "opus"), window(used: 60, weekly: true),
                       window(used: 10, scope: "opus"), window(used: 30)]
        let reading = usage(.cursor, "cursor", windows: windows)
        let line = try #require(glance([account(reading)]).providers.first?.accounts.first)
        #expect(line.groups.flatMap(\.limits).map(\.window) == [windows[3], windows[1], windows[2], windows[0]])
    }

    /// Three limits are shown and the rest counted.
    @Test func threeLimitsAreShownAndTheRestCounted() throws {
        let windows = [window(used: 10), window(used: 60, weekly: true), window(used: 5, scope: "a"),
                       window(used: 70, scope: "b"), window(used: 20, scope: "c")]
        let reading = usage(.cursor, "cursor", windows: windows)
        let line = try #require(glance([account(reading)]).providers.first?.accounts.first)
        let shown = line.groups.flatMap(\.limits).map(\.row.key)
        let chosen = Set(UsagePresentations.compactWindows(reading, now: now).map { key(reading, $0) })
        #expect(Set(shown) == chosen)
        #expect(shown == windows.map { key(reading, $0) }.filter(chosen.contains))
        #expect(line.moreLimits == 2)
    }

    /// Hiding one limit would cost the line that says so: four limits are all shown.
    @Test func fourLimitsAreAllShown() throws {
        let windows = [window(used: 10), window(used: 60, weekly: true), window(used: 5, scope: "a"),
                       window(used: 70, scope: "b")]
        let line = try #require(glance([account(usage(.cursor, "cursor", windows: windows))]).providers.first?.accounts.first)
        #expect(line.groups.flatMap(\.limits).count == 4)
        #expect(line.moreLimits == 0)
    }

    /// A pinned limit and a limit with a verdict are never among the folded ones.
    @Test func aPinnedLimitAndALimitWithAVerdictAreNotFolded() throws {
        let quiet = window(used: 1, scope: "quiet"), running = window(used: 2, scope: "running")
        let hidden = [window(used: 3, scope: "x"), window(used: 4, scope: "y")]
        let windows = [window(used: 10), window(used: 60, weekly: true), window(used: 30, scope: "a"),
                       window(used: 40, scope: "b"), quiet, running] + hidden
        let reading = usage(.cursor, "cursor", windows: windows)
        let made = glance([account(reading)],
                          pace: [key(reading, running): .depleting(at: now.addingTimeInterval(40 * 60))],
                          pins: [key(reading, quiet)])
        let line = try #require(made.providers.first?.accounts.first)
        let shown = Set(line.groups.flatMap(\.limits).map(\.row.key))
        #expect(shown.contains(key(reading, quiet)))
        #expect(shown.contains(key(reading, running)))
        #expect(hidden.allSatisfy { !shown.contains(key(reading, $0)) })
        #expect(line.moreLimits == 3)
    }

    /// A model's limits stand under the model's name, as rows a glance can read.
    @Test func aModelsLimitsStandUnderItsName() throws {
        let windows = [window(used: 10, scope: "opus"), window(used: 20, weekly: true, scope: "opus")]
        let line = try #require(glance([account(usage(.antigravity, "a", windows: windows))]).providers.first?.accounts.first)
        #expect(line.groups.map(\.caption) == UsageText.menuGroups(windows, among: windows).map(\.caption))
        #expect(line.groups.count == 1)
        #expect(line.groups[0].caption != nil)
        #expect(line.groups[0].limits.allSatisfy { $0.row.left != nil })
    }

    // MARK: - Where a verdict is said

    /// The verdict stands on the nearest heading over its limit: for a limit of the whole plan
    /// that is the account's line, and only the earliest of them stands there.
    @Test func withAccountLinesTheVerdictStandsOnTheAccountsLine() throws {
        let session = window(used: 40), week = window(used: 30, weekly: true)
        let reading = usage(.codex, "a", windows: [session, week])
        let made = glance([account(reading), account(usage(.codex, "b"), name: "Side")],
                          pace: [key(reading, session): .depleting(at: now.addingTimeInterval(20 * 60)),
                                 key(reading, week): .depleting(at: now.addingTimeInterval(2 * day))])
        let line = try #require(made.providers.first?.accounts.first)
        let word = try #require(line.word)
        guard case .verdict(let verdict) = word.kind else {
            Issue.record("expected a verdict, got \(word.kind)")
            return
        }
        #expect(verdict.windowKey == key(reading, session))
        #expect(word.text == L10n.t(.usageVerdictShort, line.groups[0].limits[0].row.label, "20m"))
        #expect(word.stressed)
        #expect(line.groups.allSatisfy { $0.word == nil })
    }

    /// A limit under a model's caption is named by its kind alone, so its verdict stands on the
    /// caption — on the account's line "Weekly" would not say which model's. This holds with an
    /// account line over it as well as without.
    @Test func aModelsVerdictStandsOnTheModelsCaptionEvenUnderAnAccountLine() throws {
        let scoped = [window(used: 40, scope: "opus"), window(used: 10, weekly: true, scope: "opus")]
        let plain = window(used: 40)
        let reading = usage(.codex, "a", windows: [plain] + scoped)
        let made = glance([account(reading), account(usage(.codex, "b"), name: "Side")],
                          pace: [key(reading, scoped[0]): .depleting(at: now.addingTimeInterval(20 * 60)),
                                 key(reading, plain): .depleting(at: now.addingTimeInterval(2 * hour))])
        let line = try #require(made.providers.first?.accounts.first)
        let captioned = try #require(line.groups.first { $0.caption != nil })
        #expect(captioned.word?.text == L10n.t(.usageVerdictShort, captioned.limits[0].row.label, "20m"))
        // The account's line carries the plan's own limit, not the model's earlier one.
        #expect(line.word?.text == L10n.t(.usageVerdictShort, line.groups[0].limits[0].row.label, "2h"))
    }

    /// Without account lines the model's caption carries it; without that, the tool's own line —
    /// which is where the one account's word is drawn.
    @Test func withoutAccountLinesTheCaptionOrTheToolsLineCarriesIt() throws {
        let plain = window(used: 40)
        let scoped = [window(used: 40, scope: "opus"), window(used: 10, weekly: true, scope: "opus")]
        let cursor = usage(.cursor, "cursor", windows: [plain])
        let anti = usage(.antigravity, "a", windows: scoped)
        let made = glance([account(cursor), account(anti)],
                          pace: [key(cursor, plain): .depleting(at: now.addingTimeInterval(2 * hour)),
                                 key(anti, scoped[0]): .depleting(at: now.addingTimeInterval(2 * hour))])
        let onTool = try #require(made.providers.first { $0.provider == .cursor }?.accounts.first)
        #expect(onTool.word?.text == L10n.t(.usageVerdictShort, onTool.groups[0].limits[0].row.label, "2h"))
        #expect(onTool.word?.stressed == false)

        let onCaption = try #require(made.providers.first { $0.provider == .antigravity }?.accounts.first)
        #expect(onCaption.word == nil)
        #expect(onCaption.groups[0].word?.text
            == L10n.t(.usageVerdictShort, onCaption.groups[0].limits[0].row.label, "2h"))
    }

    /// A forecast under a minute away is still "about a minute", never "now".
    @Test func aVerdictUnderAMinuteAwayIsWrittenAsAMinute() throws {
        let session = window(used: 40)
        let reading = usage(.cursor, "cursor", windows: [session])
        let made = glance([account(reading)], pace: [key(reading, session): .depleting(at: now.addingTimeInterval(20))])
        let line = try #require(made.providers.first?.accounts.first)
        #expect(line.word?.text == L10n.t(.usageVerdictShort, line.groups[0].limits[0].row.label, "1m"))
    }

    // MARK: - Identity

    /// Two limits equal in every field are still two rows, each with an id of its own, and a
    /// caption's group is the same group whichever of its limits comes first.
    @Test func equalLimitsAreTwoRowsAndGroupsKeepTheirIdentity() throws {
        let twin = window(used: 30, weekly: true, scope: "x")
        let line = try #require(glance([account(usage(.cursor, "cursor", windows: [twin, twin]))])
            .providers.first?.accounts.first)
        let limits = line.groups.flatMap(\.limits)
        #expect(limits.count == 2)
        #expect(Set(limits.map(\.id)).count == 2)
        #expect(Set(line.groups.map(\.id)).count == line.groups.count)

        let opus = [window(used: 10, scope: "opus"), window(used: 20, weekly: true, scope: "opus")]
        let both = try #require(glance([account(usage(.antigravity, "a", windows: opus))]).providers.first?.accounts.first)
        let one = try #require(glance([account(usage(.antigravity, "a", windows: [opus[1], opus[0]]))])
            .providers.first?.accounts.first)
        #expect(both.groups.map(\.id) == one.groups.map(\.id))
    }

    // MARK: - The rows

    /// The heading says the pace, so the row's one mark is left to the level and to "not current".
    @Test func aRowInTheMenuCarriesNoPaceMark() throws {
        let session = window(used: 40)
        let reading = usage(.cursor, "cursor", windows: [session])
        let made = glance([account(reading)], pace: [key(reading, session): .depleting(at: now.addingTimeInterval(1200))])
        let row = try #require(made.providers.first?.accounts.first?.groups.first?.limits.first?.row)
        #expect(row.marker == nil)
        #expect(row.verdict != nil)
        // VoiceOver hears the verdict on the row itself.
        #expect(row.summary.contains(L10n.t(.usageRunsOut, UsageText.countdown(to: now.addingTimeInterval(1200), from: now))))
    }

    // MARK: - What closes an account

    @Test func aFailureAndAConnectionOfferStayUnderTheAccount() throws {
        let failed = usage(.opencode, "o", windows: [window(used: 40)], state: .failed(.timeout))
        let waiting = usage(.cursor, "cursor", state: .unavailable(.connectionRequired))
        let made = glance([account(failed), account(waiting)])
        #expect(made.providers.first { $0.provider == .opencode }?.accounts.first?.closing
            == .note(try #require(UsageText.reason(for: failed)), failure: true))
        #expect(made.providers.first { $0.provider == .cursor }?.accounts.first?.closing == .connect)
    }
}

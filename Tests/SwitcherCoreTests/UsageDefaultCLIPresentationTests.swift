import Foundation
import Testing
@testable import SwitcherCore

@Suite("The default CLI sign-in is shown on the saved account it is, not on a row of its own")
struct UsageDefaultCLIPresentationTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func account(_ id: String, name: String, email: String, active: Bool = false) -> AccountStatus {
        AccountStatus(id: id, label: name, customName: name, defaultName: email, email: email,
                      accountUuid: "u-\(id)", orgUuid: "o-\(id)", isActive: active,
                      snapshot: .ready, capturedAt: nil, sessionExpiresAt: nil)
    }

    private func status(_ accounts: [AccountStatus]) -> SwitcherStatus {
        let active = accounts.first(where: \.isActive)
        let claude = ClaudeStatus(installed: true, running: active != nil, pid: 1, version: "1",
                                  activeAccountUuid: active?.accountUuid, activeOrgUuid: active?.orgUuid,
                                  activeEmail: active?.email, codeSessions: 0)
        return SwitcherStatus(claude: claude, accounts: accounts, relaunchers: [], suspendedRelaunchers: [],
                              originalBackup: nil, pendingJournal: false, nativeMultiAccount: false, warnings: [])
    }

    private func reading(_ ref: String, state: UsageState = .ok, age: TimeInterval = 0,
                         cliAccount: String? = nil) -> AccountUsage {
        let window = UsageWindow(durationMinutes: 300, usedPercent: 40, resetsAt: now.addingTimeInterval(3600))
        return AccountUsage(id: "claude:\(ref)", provider: .claude, accountRef: ref, label: "CLI sign-in",
                            plan: nil, windows: state == .ok ? [window] : [], state: state,
                            readAt: now.addingTimeInterval(-age), toolVersion: nil,
                            defaultCLIAccountID: cliAccount)
    }

    private func presentations(_ readings: [AccountUsage], _ accounts: [AccountStatus]) -> [UsageAccountPresentation] {
        UsagePresentations.accounts(
            readings: readings,
            installations: [UsageInstallation(provider: .claude, cli: URL(fileURLWithPath: "/bin/x"), app: nil)],
            claude: status(accounts), codex: nil, now: now)
    }

    /// The CLI's reading is the account's: one row, under the account's own name and email, in the
    /// account's place in the list.
    @Test func theSignInIsShownOnItsAccount() throws {
        let accounts = [account("a", name: "Personal", email: "me@example.com"),
                        account("b", name: "Work", email: "work@example.com")]
        let out = presentations([reading("cli", cliAccount: "b")], accounts)
        #expect(out.map(\.name) == ["Personal", "Work"])
        let work = try #require(out.last)
        #expect(work.usage.id == "claude:cli")
        #expect(!work.usage.windows.isEmpty)
        #expect(work.email == "work@example.com")
        #expect(work.owner == .claude("b"))
        #expect(work.badgeActive)
        #expect(work.currentEnvironments == [.cli])
        // The other account is untouched, and nothing is said about it.
        #expect(out[0].usage.id == "claude:app:a")
        #expect(out[0].currentEnvironments.isEmpty)
    }

    /// Open in the app and signed in on the CLI: both are said, on the one row.
    @Test func anAccountCanBeInUseInBothPlaces() throws {
        let accounts = [account("a", name: "Work", email: "work@example.com", active: true)]
        let out = presentations([reading("cli", cliAccount: "a")], accounts)
        #expect(out.count == 1)
        #expect(out[0].currentEnvironments == [.app, .cli])
    }

    /// An account with a CLI profile of its own keeps showing that profile's reading — the one its
    /// pins and the menu bar choice hold on to. The CLI's reading of the same account is not listed
    /// beside it; the row only says the CLI is in use there.
    @Test func anAccountWithItsOwnProfileKeepsItsOwnReading() throws {
        let accounts = [account("a", name: "Work", email: "work@example.com")]
        let out = presentations([reading("cli", cliAccount: "a"), reading("app:a")], accounts)
        #expect(out.count == 1)
        #expect(out[0].usage.id == "claude:app:a")
        #expect(out[0].currentEnvironments == [.cli])
    }

    /// The profile could not be read and the CLI could: the row shows what was read just now
    /// rather than the profile's last known numbers.
    @Test func whenTheProfileCannotBeReadTheSignInsReadingIsShown() throws {
        let accounts = [account("a", name: "Work", email: "work@example.com")]
        let out = presentations([reading("cli", cliAccount: "a"), reading("app:a", state: .failed(.timeout))],
                                accounts)
        #expect(out.count == 1)
        #expect(out[0].usage.id == "claude:cli")
        #expect(out[0].usage.state == .ok)
    }

    /// Neither could be read: the account's own reading, which is the one that keeps last known numbers.
    @Test func whenNeitherReadsTheAccountsOwnReadingIsShown() throws {
        let accounts = [account("a", name: "Work", email: "work@example.com")]
        let out = presentations([reading("cli", state: .failed(.timeout), cliAccount: "a"),
                                 reading("app:a", state: .failed(.timeout))], accounts)
        #expect(out.count == 1)
        #expect(out[0].usage.id == "claude:app:a")
    }

    /// The CLI said who it is but its limits could not be read: the account's row says why, and
    /// still says the CLI is in use there — that much was confirmed just now.
    @Test func aSignInWhoseLimitsCouldNotBeReadIsStillInUse() throws {
        let accounts = [account("a", name: "Work", email: "work@example.com")]
        let out = presentations([reading("cli", state: .failed(.timeout), cliAccount: "a")], accounts)
        #expect(out.count == 1)
        #expect(out[0].usage.id == "claude:cli")
        #expect(out[0].usage.state == .failed(.timeout))
        #expect(out[0].currentEnvironments == [.cli])
    }

    /// Only the default CLI's reading says whose sign-in it is. A profile reading is its own account's.
    @Test func onlyTheDefaultCLIsReadingCarriesTheSignIn() throws {
        let accounts = [account("a", name: "Work", email: "work@example.com"),
                        account("b", name: "Home", email: "home@example.com")]
        let out = presentations([reading("app:a", cliAccount: "b"), reading("app:b")], accounts)
        #expect(out.map(\.usage.id) == ["claude:app:a", "claude:app:b"])
        #expect(out.allSatisfy { $0.currentEnvironments.isEmpty })
    }

    /// A sign-in that is none of the saved accounts keeps its own row, as before.
    @Test func anUnknownSignInKeepsItsOwnRow() {
        let accounts = [account("a", name: "Work", email: "work@example.com")]
        let unknown = presentations([reading("cli")], accounts)
        #expect(unknown.map(\.usage.id) == ["claude:cli", "claude:app:a"])
        #expect(unknown[0].owner == nil)
        // An account that is no longer saved cannot carry the reading either.
        let gone = presentations([reading("cli", cliAccount: "zz")], accounts)
        #expect(gone.map(\.usage.id) == ["claude:cli", "claude:app:a"])
    }

    /// An old reading still belongs to the account, but it no longer says the CLI is in use there.
    @Test func anAgedReadingIsNotInUse() {
        let accounts = [account("a", name: "Work", email: "work@example.com")]
        let out = presentations([reading("cli", age: UsagePresentations.verifiedAgeLimit + 1, cliAccount: "a")],
                                accounts)
        #expect(out.count == 1)
        #expect(out[0].usage.id == "claude:cli")
        #expect(out[0].currentEnvironments.isEmpty)
        #expect(!out[0].badgeActive)
    }

    /// "In use" and its places are one fact told two ways.
    @Test func inUseMeansInUseSomewhere() {
        let accounts = [account("a", name: "Personal", email: "me@example.com", active: true),
                        account("b", name: "Work", email: "work@example.com")]
        for row in presentations([reading("cli", cliAccount: "b")], accounts)
            + presentations([reading("cli")], accounts) {
            #expect(row.badgeActive == !row.currentEnvironments.isEmpty, "\(row.name)")
        }
    }

    /// With the account's own profile also read, the CLI's reading of the same sign-in is on no row.
    /// It is a second reading of one sign-in, and what the list leaves out must not speak on its
    /// own elsewhere: no second alert, no second entry among the menu bar's choices.
    @Test func theReadingTheListLeavesOutIsKnown() {
        let both = [reading("app:b"), reading("cli", cliAccount: "b")]
        #expect(ClaudeDefaultCLI.unshown(both, savedAccountIDs: ["a", "b"]) == ["claude:cli"])
    }

    /// The CLI's reading is the one on the row when the account has no reading of its own, or its
    /// own could not be read.
    @Test func theReadingOnTheRowIsNotLeftOut() {
        let saved: Set<String> = ["a", "b"]
        #expect(ClaudeDefaultCLI.unshown([reading("cli", cliAccount: "b")], savedAccountIDs: saved).isEmpty)
        let ownFailed = [reading("app:b", state: .notReporting), reading("cli", cliAccount: "b")]
        #expect(ClaudeDefaultCLI.unshown(ownFailed, savedAccountIDs: saved).isEmpty)
    }

    /// A sign-in that is no saved account keeps its own row, and so does one nobody answered for.
    @Test func aSignInThatIsNoSavedAccountIsNotLeftOut() {
        let saved: Set<String> = ["a", "b"]
        #expect(ClaudeDefaultCLI.unshown([reading("app:b"), reading("cli", cliAccount: "z")], savedAccountIDs: saved).isEmpty)
        #expect(ClaudeDefaultCLI.unshown([reading("app:b"), reading("cli")], savedAccountIDs: saved).isEmpty)
        // Nor when the account it was saved as is gone from the list and its profile's reading is not yet.
        #expect(ClaudeDefaultCLI.standIns([reading("app:z"), reading("cli", cliAccount: "z")], savedAccountIDs: saved).isEmpty)
    }

    /// What `unshown` names is exactly what the list has no row for.
    @Test func theLeftOutReadingIsTheOneWithoutARow() {
        let accounts = [account("a", name: "Personal", email: "me@example.com"),
                        account("b", name: "Work", email: "work@example.com")]
        for readings in [[reading("app:b"), reading("cli", cliAccount: "b")],
                         [reading("app:b", state: .notReporting), reading("cli", cliAccount: "b")],
                         [reading("cli", cliAccount: "b")],
                         [reading("app:b"), reading("cli")]] {
            let shown = Set(presentations(readings, accounts).map(\.id))
            let unshown = ClaudeDefaultCLI.unshown(readings, savedAccountIDs: Set(accounts.map(\.id)))
            #expect(Set(readings.map(\.id)).subtracting(shown).intersection(["claude:cli"]) == unshown)
        }
    }

    /// `shown` drops only the duplicate default CLI reading while preserving order and other providers.
    @Test func shownReadingsDropOnlyTheDuplicateDefaultCLI() {
        let codex = AccountUsage(id: "codex:work", provider: .codex, accountRef: "work", label: "Work",
                                 plan: nil, windows: [], state: .ok, readAt: now, toolVersion: nil)
        let saved: Set<String> = ["a", "b"]
        let duplicate = [reading("cli", cliAccount: "b"), reading("app:b"), codex]
        #expect(ClaudeDefaultCLI.shown(duplicate, savedAccountIDs: saved).map(\.id) == ["claude:app:b", "codex:work"])

        let cliFallback = [reading("cli", cliAccount: "b"), reading("app:b", state: .failed(.timeout)), codex]
        #expect(ClaudeDefaultCLI.shown(cliFallback, savedAccountIDs: saved).map(\.id)
                == ["claude:cli", "claude:app:b", "codex:work"])

        let separateCLI = [reading("cli"), reading("app:b"), codex]
        #expect(ClaudeDefaultCLI.shown(separateCLI, savedAccountIDs: saved).map(\.id)
                == ["claude:cli", "claude:app:b", "codex:work"])
    }

    /// The Guide's Claude CLI row follows the default CLI's own confirmed account, never an
    /// earlier saved profile.
    @Test func defaultCLIReadingFollowsTheConfirmedAccount() {
        let saved: Set<String> = ["a", "b"]
        let multi = [reading("cli", cliAccount: "b"), reading("app:a"), reading("app:b")]
        #expect(ClaudeDefaultCLI.defaultCLIReading(in: multi, savedAccountIDs: saved)?.id == "claude:app:b")

        let bFailed = [reading("cli", cliAccount: "b"), reading("app:a"), reading("app:b", state: .failed(.timeout))]
        #expect(ClaudeDefaultCLI.defaultCLIReading(in: bFailed, savedAccountIDs: saved)?.id == "claude:cli")

        let unlinked = [reading("cli"), reading("app:a")]
        #expect(ClaudeDefaultCLI.defaultCLIReading(in: unlinked, savedAccountIDs: saved)?.id == "claude:cli")

        #expect(ClaudeDefaultCLI.defaultCLIReading(in: [reading("app:a")], savedAccountIDs: saved) == nil)
    }

    /// Filtering eligibility before folding keeps a live default CLI reading when the saved
    /// Desktop account's own profile reading was excluded for Desktop expiry.
    @Test func eligibilityBeforeShownKeepsLiveDefaultCLIWhenOwnProfileExcluded() {
        let saved: Set<String> = ["a", "b"]
        let expiredOwnExcluded = [reading("cli", cliAccount: "b"), reading("app:a")]
        #expect(ClaudeDefaultCLI.shown(expiredOwnExcluded, savedAccountIDs: saved).map(\.id)
                == ["claude:cli", "claude:app:a"])
    }

    /// A saved account's profile reading can borrow the default CLI's log summary only while the
    /// default CLI is freshly confirmed as that exact account and folded onto it.
    @Test func foldedDefaultCLIRequiresFreshConfirmedMatch() {
        let saved: Set<String> = ["a", "b"]
        let ownA = reading("app:a")
        let ownB = reading("app:b")
        let cliB = reading("cli", cliAccount: "b")
        let all = [cliB, ownA, ownB]

        #expect(ClaudeDefaultCLI.foldedDefaultCLI(for: ownB, in: all, savedAccountIDs: saved, now: now)?.id
                == "claude:cli")
        #expect(ClaudeDefaultCLI.foldedDefaultCLI(for: ownA, in: all, savedAccountIDs: saved, now: now) == nil)
        #expect(ClaudeDefaultCLI.foldedDefaultCLI(for: cliB, in: all, savedAccountIDs: saved, now: now) == nil)

        // Unconfirmed, failed, or aged CLI readings never link logs across accounts.
        let unconfirmed = [reading("cli"), ownB]
        #expect(ClaudeDefaultCLI.foldedDefaultCLI(for: ownB, in: unconfirmed, savedAccountIDs: saved, now: now) == nil)

        let failedCLI = [reading("cli", state: .failed(.timeout), cliAccount: "b"), ownB]
        #expect(ClaudeDefaultCLI.foldedDefaultCLI(for: ownB, in: failedCLI, savedAccountIDs: saved, now: now) == nil)

        let staleCLI = AccountUsage(id: "claude:cli", provider: .claude, accountRef: "cli",
                                    label: "CLI sign-in", plan: nil, windows: [], state: .ok,
                                    readAt: now.addingTimeInterval(-(UsagePresentations.verifiedAgeLimit + 1)),
                                    toolVersion: nil, defaultCLIAccountID: "b")
        #expect(ClaudeDefaultCLI.foldedDefaultCLI(for: ownB, in: [staleCLI, ownB],
                                                  savedAccountIDs: saved, now: now) == nil)
    }

    /// Numbers just read come before ones held through a failed read, whichever row has them. The other
    /// reading of the sign-in is then the one without a row, and does not speak a second time.
    @Test func numbersJustReadComeBeforeHeldOnes() {
        let accounts = [account("b", name: "Work", email: "work@example.com")], saved: Set<String> = ["b"]
        let heldOwn = reading("app:b").held(age: 400, now: now)
        let freshCLI = reading("cli", cliAccount: "b"), heldCLI = freshCLI.held(age: 400, now: now)
        #expect(presentations([heldOwn, freshCLI], accounts).map(\.usage.id) == ["claude:cli"])
        #expect(ClaudeDefaultCLI.unshown([heldOwn, freshCLI], savedAccountIDs: saved) == ["claude:app:b"])
        #expect(ClaudeDefaultCLI.shown([heldOwn, freshCLI], savedAccountIDs: saved).map(\.id) == ["claude:cli"])
        // Nor does it date the list's footer.
        #expect(UsagePresentations.listReadAt(ClaudeDefaultCLI.shown([heldOwn, freshCLI], savedAccountIDs: saved), now: now) == now)
        #expect(presentations([heldOwn, heldCLI], accounts).map(\.usage.id) == ["claude:app:b"])
        #expect(ClaudeDefaultCLI.unshown([heldOwn, heldCLI], savedAccountIDs: saved) == ["claude:cli"])
        // The profile's own failure is told while the row shows what the CLI just read, not beside the CLI's own.
        let failedOwn = reading("app:b", state: .failed(.network))
        #expect(ClaudeDefaultCLI.unshown([failedOwn, freshCLI], savedAccountIDs: saved).isEmpty)
        #expect(ClaudeDefaultCLI.unshown([failedOwn, heldCLI], savedAccountIDs: saved) == ["claude:app:b"])
        // What only the profile has to say is told whichever reading the row shows: it is signed out.
        let signedOut = reading("app:b", state: .unavailable(.noSignIn))
        #expect(ClaudeDefaultCLI.unshown([signedOut, heldCLI], savedAccountIDs: saved).isEmpty)
        // A CLI that did not answer the last read confirms nothing for the account's logs.
        #expect(ClaudeDefaultCLI.foldedDefaultCLI(for: reading("app:b"), in: [reading("app:b"), heldCLI],
                                                  savedAccountIDs: saved, now: now) == nil)
    }

    /// The profile tells why it could not be read, or that it is signed out, and is still not what the row shows:
    /// a limit chosen on it is the row's, and one the row has warned about is not warned about again when the
    /// profile can be read.
    @Test(arguments: [UsageState.failed(.network), .unavailable(.noSignIn), .notReporting])
    func aProfileWithSomethingToSayHasNoRowEither(state: UsageState) {
        func round(_ own: UsageState, used: Double) -> [AccountUsage] {
            [reading("cli", cliAccount: "b"), reading("app:b", state: own)].map {
                var usage = $0
                usage.windows = usage.windows.map {
                    UsageWindow(durationMinutes: $0.durationMinutes, usedPercent: used, resetsAt: $0.resetsAt)
                }
                return usage
            }
        }
        func standIns(_ readings: [AccountUsage]) -> [String: String] {
            ClaudeDefaultCLI.standIns(readings, savedAccountIDs: ["b"])
        }
        let first = round(state, used: 85), then = round(.ok, used: 90)
        #expect(standIns(first) == ["claude:app:b": "claude:cli"] && standIns(then) == ["claude:cli": "claude:app:b"])
        #expect(ClaudeDefaultCLI.shown(first, savedAccountIDs: ["b"]).map(\.id) == ["claude:cli", "claude:app:b"])
        let chosen = UsagePriority.key(then[1], then[1].windows[0])
        for (readings, left) in [(first, "15%"), (then, "10%")] {
            let title = MenuBarTitle.usageTitle(usages: readings, standIns: standIns(readings), pins: [], chosen: chosen, now: now)
            #expect(title?.contains(left) == true)
        }
        let warned = UsageAlerts.update(usages: first, threshold: 80, alerted: [:], standIns: standIns(first), now: now)
        #expect(warned.alerts.map(\.usage.id) == ["claude:cli"])
        #expect(UsageAlerts.update(usages: then, threshold: 80, alerted: warned.alerted, standIns: standIns(then), now: now).alerts.isEmpty)
    }

    /// Neither was just read: the later numbers stand, current or greyed, so the row never goes back to older ones.
    /// Its other reading has no row, and says nothing of its own.
    @Test(arguments: [(214, 541), (274, 601), (634, 961), (900, 901)] as [(TimeInterval, TimeInterval)])
    func ofTwoOldReadingsTheLaterStands(_ later: TimeInterval, _ earlier: TimeInterval) throws {
        let accounts = [account("b", name: "Work", email: "work@example.com")], saved: Set<String> = ["b"]
        /// As the row has it after two more reads failed.
        func old(_ usage: AccountUsage, _ age: TimeInterval) -> AccountUsage {
            var failed = usage
            failed.state = .failed(.network); failed.windows = []; failed.readAt = now
            var read = usage
            read.windows = [UsageWindow(durationMinutes: 10080, usedPercent: 40, resetsAt: now.addingTimeInterval(86_400))]
            read.readAt = now.addingTimeInterval(-age)
            return UsageReadMerge.merged(failed, onto: read, now: now)
        }
        for (shown, other) in [("cli", "app:b"), ("app:b", "cli")] {
            let rows = [old(reading(shown, cliAccount: shown == "cli" ? "b" : nil), later),
                        old(reading(other, cliAccount: other == "cli" ? "b" : nil), earlier)]
            #expect(presentations(rows, accounts).map(\.usage.id) == ["claude:" + shown])
            #expect(ClaudeDefaultCLI.standIns(rows, savedAccountIDs: saved) == ["claude:" + other: "claude:" + shown])
            #expect(ClaudeDefaultCLI.unshown(rows, savedAccountIDs: saved) == ["claude:" + other])
            // One that has no numbers left, or is signed out, does not take the place of old ones. The second is
            // still told where only the profile knows it.
            for state in [UsageState.failed(.network), .unavailable(.noSignIn)] {
                let empty = reading(other, state: state, cliAccount: other == "cli" ? "b" : nil)
                #expect(presentations([rows[0], empty], accounts).map(\.usage.id) == ["claude:" + shown])
                let isTold = other == "app:b" && state == .unavailable(.noSignIn)
                #expect(ClaudeDefaultCLI.unshown([rows[0], empty], savedAccountIDs: saved) == (isTold ? [] : ["claude:" + other]))
            }
        }
    }

    /// What only the profile has to say while its row shows what the CLI read is said under the account's name.
    @Test func theRowsNameIsTheProfilesToo() {
        let accounts = [account("a", name: "Personal", email: "me@example.com"),
                        account("b", name: "Work", email: "work@example.com")]
        let cli = reading("cli", cliAccount: "b"), signedOut = reading("app:b", state: .unavailable(.noSignIn))
        let rows = presentations([cli, signedOut], accounts)
        #expect(rows.map(\.usage.id) == ["claude:app:a", "claude:cli"])
        for (usage, name) in [(signedOut, "Work"), (cli, "Work"), (reading("app:a"), "Personal")] {
            #expect(rows.filter { $0.isRow(of: usage.id) }.map(\.name) == [name])
        }
        #expect(!rows.contains { $0.isRow(of: "claude:app:c") })
    }

    /// An open Details window follows its account: the row can change which of the two readings it shows under it,
    /// and the CLI can sign in as someone else.
    @Test func anOpenWindowFollowsItsAccount() throws {
        let accounts = [account("a", name: "Personal", email: "me@example.com"),
                        account("b", name: "Work", email: "work@example.com")]
        let own = reading("app:b"), unread = reading("app:b", state: .failed(.timeout))
        let moments = [[reading("cli", cliAccount: "b"), own], [reading("cli", cliAccount: "b"), unread],
                       [reading("cli", cliAccount: "a"), own], [reading("cli", cliAccount: "b")],
                       [reading("cli", cliAccount: "a")]].map { presentations($0, accounts) }
        #expect(moments.map { $0.map(\.id) } == [["claude:app:a", "claude:app:b"], ["claude:app:a", "claude:cli"],
                                                ["claude:cli", "claude:app:b"], ["claude:app:a", "claude:cli"],
                                                ["claude:cli", "claude:app:b"]])
        for opened in moments {
            let window = try #require(opened.last).stableID
            for rows in moments { #expect(rows.filter { $0.isRow(of: window) }.map(\.name) == ["Work"]) }
        }
        // A sign-in that is not saved, or another tool's row, is only its own reading's.
        let unsaved = presentations([reading("cli")], accounts)
        #expect(unsaved.map(\.stableID).sorted() == ["claude:app:a", "claude:app:b", "claude:cli"])
    }

    /// Both were just read: the account's own, though the CLI's came a moment later.
    @Test func theAccountsOwnReadingComesFirstWhenBothWereRead() {
        let accounts = [account("b", name: "Work", email: "work@example.com")]
        let rows = [reading("app:b", age: 10), reading("cli", cliAccount: "b")]
        #expect(presentations(rows, accounts).map(\.usage.id) == ["claude:app:b"])
        #expect(ClaudeDefaultCLI.standIns(rows, savedAccountIDs: ["b"]) == ["claude:cli": "claude:app:b"])
    }

    /// The CLI said who it is at its last read, even though its limits did not come with it: the numbers it
    /// holds may be older than that answer.
    @Test func theAccountTheCLINamedLastIsInUse() {
        let accounts = [account("b", name: "Work", email: "work@example.com")]
        let named = reading("cli", cliAccount: "b").held(age: 660, now: now)
        #expect(!named.standsForNow(at: now) && now.timeIntervalSince(named.namedAt) == 330)
        #expect(presentations([named], accounts).map(\.currentEnvironments) == [[.cli]])
        // It could not say who it is at that read: what it said eleven minutes ago has aged.
        var silent = reading("cli")
        silent.state = .failed(.network); silent.windows = []; silent.readAt = now.addingTimeInterval(-330)
        let unsaid = UsageReadMerge.merged(silent, onto: reading("cli", age: 660, cliAccount: "b"), now: silent.readAt)
        #expect(unsaid.isHeld && unsaid.defaultCLIAccountID == "b")
        #expect(presentations([unsaid], accounts).map(\.currentEnvironments) == [[]])
        // It said so at the read before that one, five minutes ago.
        silent.readAt = now
        let since = UsageReadMerge.merged(silent, onto: reading("cli", cliAccount: "b").held(age: 590, now: now), now: now)
        #expect(since.isHeld && since.attempt?.at == now && now.timeIntervalSince(since.namedAt) == 260)
        let longAgo = reading("cli", cliAccount: "b").held(age: 960, now: now)
        #expect(presentations([longAgo], accounts).map(\.currentEnvironments) == [[]])
    }

    /// An account that shows the default CLI's usage is linked to a CLI quota: it is not told otherwise.
    @Test func anAccountCarryingTheSignInIsNotCalledUnlinked() throws {
        let accounts = [account("a", name: "Work", email: "work@example.com")]
        let carried = try #require(presentations([reading("cli", cliAccount: "a")], accounts).first)
        #expect(!UsagePresentations.claudeAppUnlinked(usage: carried.usage, boundAccountIDs: []))
        let plain = try #require(presentations([reading("cli")], accounts).last)
        #expect(UsagePresentations.claudeAppUnlinked(usage: plain.usage, boundAccountIDs: []))
    }
}

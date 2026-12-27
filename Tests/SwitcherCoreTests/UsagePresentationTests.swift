import Foundation
import Testing
@testable import SwitcherCore

private func usage(_ p: UsageProvider, _ ref: String, state: UsageState = .ok,
                   age: TimeInterval = 0, auth: UsageAuthentication = .unknown,
                   identityKey: String? = nil) -> AccountUsage {
    AccountUsage(id: "\(p.rawValue):\(ref)", provider: p, accountRef: ref, label: ref,
                 plan: nil, windows: [], state: state, readAt: Date().addingTimeInterval(-age),
                 toolVersion: nil, authentication: auth, identityKey: identityKey)
}
private func inst(_ p: UsageProvider) -> UsageInstallation {
    UsageInstallation(provider: p, cli: URL(fileURLWithPath: "/bin/x"), app: nil)
}

@Suite("Usage presentation")
struct UsagePresentationTests {
    @Test("claude-only readings keep every account row, CLI env, verified when fresh")
    func claudeOnly() {
        let rows = [usage(.claude, "cli", auth: .subscription, identityKey: "k"),
                    usage(.claude, "cli2", auth: .subscription, identityKey: "j")]
        let out = UsagePresentations.accounts(readings: rows, installations: [inst(.claude)],
                                              claude: nil, codex: nil, now: Date())
        #expect(out.count == 2)
        #expect(out.allSatisfy { $0.environment == .cli && $0.login == .verified })
    }

    @Test("exactly three providers present -> three presentations")
    func three() {
        let rows = [usage(.claude, "cli"), usage(.codex, "standard"), usage(.cursor, "cursor")]
        let out = UsagePresentations.accounts(
            readings: rows, installations: [.claude, .codex, .cursor].map { inst($0) },
            claude: nil, codex: nil, now: Date())
        #expect(out.count == 3)
        #expect(out.map { $0.usage.provider } == [.claude, .codex, .cursor])
    }

    @Test("same-email CLI and App stay distinct owners, no quota fabricated for App")
    func cliVsApp() {
        let acc = AccountStatus(id: "acc1", label: "Work", customName: nil,
                                defaultName: "a@x.com", email: "a@x.com",
                                accountUuid: "u1", orgUuid: "o1", isActive: true,
                                snapshot: .ready, capturedAt: nil, sessionExpiresAt: nil)
        let cs = ClaudeStatus(installed: true, running: true, pid: 1, version: "1",
                              activeAccountUuid: "u1", activeOrgUuid: "o1",
                              activeEmail: "a@x.com", codeSessions: 0)
        let claude = SwitcherStatus(
            claude: cs, accounts: [acc],
            relaunchers: [], suspendedRelaunchers: [], originalBackup: nil,
            pendingJournal: false, nativeMultiAccount: false, warnings: [])
        let rows = [usage(.claude, "cli", auth: .subscription, identityKey: "k")]
        let out = UsagePresentations.accounts(readings: rows, installations: [inst(.claude)],
                                              claude: claude, codex: nil, now: Date())
        #expect(out.count == 2)
        let cli = out.first { $0.environment == .cli }
        let app = out.first { $0.environment == .app }
        #expect(cli?.usage.id == "claude:cli" && app?.usage.id == "claude:app:acc1")
        #expect(app?.login == .saved && app?.badgeActive == true)
        #expect(app?.usage.windows.isEmpty == true) // App quota never fabricated
    }

    @Test("registered-but-uncollected codex profile gets neutral row; phantom excluded")
    func codexRegistration() {
        let codex = CodexStatus(
            installed: true, version: "1",
            accounts: [
                CodexAccount(id: "extra", kind: .found, label: "Extra", customName: nil,
                             defaultName: "Extra", home: "/h", homePath: "/h",
                             identity: nil, state: .signedIn, pids: []),
                CodexAccount(id: "standard", kind: .standard, label: "Home", customName: nil,
                             defaultName: "~", home: "/h", homePath: "/h",
                             identity: nil, state: .signedIn, pids: []),
            ], hiddenCount: 0)
        // no codex readings, no codex installation -> phantom standard must not appear
        let out = UsagePresentations.accounts(readings: [], installations: [],
                                              claude: nil, codex: codex, now: Date())
        #expect(out.count == 1)
        #expect(out[0].usage.accountRef == "extra" && out[0].usage.state == .notReporting)
    }

    @Test("stale or failed readings make no login claim")
    func honestLogin() {
        let now = Date()
        let rows = [usage(.claude, "cli", state: .ok, age: 601),        // stale -> unknown
                    usage(.claude, "cli2", state: .failed(.network))]   // failed -> unknown
        let out = UsagePresentations.accounts(readings: rows, installations: [inst(.claude)],
                                              claude: nil, codex: nil, now: now)
        #expect(out.allSatisfy { $0.login == .unknown && !$0.badgeActive })
    }

    @Test("Antigravity app-only rows use the app environment and provider glyph")
    func antigravityEnvironment() {
        let installation = UsageInstallation(
            provider: .antigravity, cli: nil, app: URL(fileURLWithPath: "/Applications/Antigravity.app"))
        let out = UsagePresentations.accounts(
            readings: [usage(.antigravity, "current")], installations: [installation],
            claude: nil, codex: nil, now: Date())
        #expect(out.first?.environment == .app)
        #expect(UsageText.providerName(.antigravity) == "Antigravity")
        #expect(UsageText.providerGlyph(.antigravity) == "sparkles")
    }

    @Test("each provider names the desktop app its icon is read from", arguments: [
        (UsageProvider.claude, "Claude.app"), (.codex, "Codex.app"), (.cursor, "Cursor.app"),
        (.grok, "Grok.app"), (.gemini, "Gemini.app"), (.antigravity, "Antigravity.app"),
        (.devin, "Devin.app"), (.opencode, "OpenCode.app"), (.copilot, "GitHub Copilot.app"),
    ])
    func providerAppName(provider: UsageProvider, app: String) {
        #expect(UsageText.providerAppName(provider) == app)
    }

    /// Cursor became Grok Build on 30 November 2026. The name people know it by stays beside the
    /// new one: xAI's `grok` CLI, which the Grok row reads, calls itself Grok Build too.
    @Test func cursorGoesByGrokBuildWithItsOldNameBeside() {
        #expect(UsageText.providerName(.cursor) == "Grok Build (Cursor)")
        #expect(UsageText.providerShortName(.cursor) == "Grok Build")
    }

    /// Whole or short, no two tools share a name; only a name with a part to drop has a short one.
    @Test func everyToolKeepsANameOfItsOwn() {
        let tools = UsageProvider.allCases
        #expect(Set(tools.map(UsageText.providerName)).count == tools.count)
        #expect(Set(tools.map(UsageText.providerShortName)).count == tools.count)
        for tool in tools where tool != .cursor {
            #expect(UsageText.providerShortName(tool) == UsageText.providerName(tool))
        }
    }
}

@Suite("Usage name draft")
struct UsageNameDraftTests {
    @Test("ordinary name seeds editable draft; unchanged cannot save")
    func ordinary() {
        let d = UsageNameDraft(currentName: "Work", customName: nil,
                               defaultName: "Work", showEmails: true)
        #expect(d.text == "Work" && !d.canSave) // unchanged is not a save
    }

    @Test("hidden-email alias starts empty+masked placeholder, disabled until edit")
    func hiddenEmail() {
        var d = UsageNameDraft(currentName: "a@x.com", customName: "a@x.com",
                               defaultName: "a@x.com", showEmails: false)
        #expect(d.text.isEmpty && !d.canSave && d.placeholder != nil)
        d.edit("Renamed")
        #expect(d.canSave && (try? d.saveValue()) == "Renamed")
    }

    @Test("restore sets intent only when an alias exists; typing clears it")
    func restore() {
        var d = UsageNameDraft(currentName: "Work", customName: "Work",
                               defaultName: "a@x.com", showEmails: true)
        #expect(d.canRestore)
        d.restoreDefault()
        let v = try? d.saveValue()
        #expect(d.restoreToDefault && v == nil)
        d.edit("New")
        #expect(!d.restoreToDefault)
        // no alias -> Default is a no-op, restore can't be armed
        let d2 = UsageNameDraft(currentName: "a@x.com", customName: nil,
                                defaultName: "a@x.com", showEmails: true)
        #expect(!d2.canRestore)
    }

    @Test("blank is INVALID never a restore; 41/newline/bidi all fail")
    func invalid() throws {
        var d = UsageNameDraft(currentName: "Work", customName: nil,
                               defaultName: "Work", showEmails: true)
        d.edit("   ")
        #expect(!d.canSave)
        #expect(throws: SwitcherError.self) { try d.saveValue() }
        d.edit(String(repeating: "a", count: 41))
        #expect(!d.canSave)
        #expect(throws: SwitcherError.self) { try d.saveValue() }
        d.edit("a\nb")
        #expect(!d.canSave)
        d.edit("a\u{202E}b")
        #expect(!d.canSave)
    }
}

extension UsagePresentationTests {
    @Test("not-linked note only for unbound saved App rows")
    func claudeAppUnlinked() {
        func row(_ id: String, _ ref: String, _ p: UsageProvider) -> AccountUsage {
            AccountUsage(id: id, provider: p, accountRef: ref, label: "x",
                         plan: nil, windows: [], state: .ok, readAt: Date(), toolVersion: nil)
        }
        let bound = row("claude:app:acc1", "app:acc1", .claude)
        let cli = row("claude:cli", "cli", .claude)
        let other = row("cursor:cursor", "app:x", .cursor)
        #expect(UsagePresentations.claudeAppUnlinked(usage: bound, boundAccountIDs: ["acc1"]) == false)
        #expect(UsagePresentations.claudeAppUnlinked(usage: bound, boundAccountIDs: []) == true)
        #expect(UsagePresentations.claudeAppUnlinked(usage: cli, boundAccountIDs: []) == false)
        #expect(UsagePresentations.claudeAppUnlinked(usage: other, boundAccountIDs: []) == false)
    }
}

/// Which numbers are current, and what the list says it was read.
extension UsagePresentationTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func row(_ provider: UsageProvider, _ state: UsageState, age: TimeInterval, windows: Int = 1) -> AccountUsage {
        AccountUsage(id: "\(provider.rawValue):a", provider: provider, accountRef: "a", label: "a", plan: nil,
                     windows: Array(repeating: UsageWindow(scope: nil, durationMinutes: 10080, usedPercent: 40,
                                                           resetsAt: Self.now.addingTimeInterval(86_400)), count: windows),
                     state: state, readAt: Self.now.addingTimeInterval(-age), toolVersion: nil)
    }

    @Test("a reading stands for now for ten minutes, whichever tool it is from", arguments: UsageProvider.allCases)
    func everyToolStandsForTenMinutes(provider: UsageProvider) {
        #expect(provider.currentReadingLimit == 600)
        #expect(row(provider, .ok, age: 0).standsForNow(at: Self.now))
        #expect(row(provider, .ok, age: 600).standsForNow(at: Self.now))
        #expect(!row(provider, .ok, age: 601).standsForNow(at: Self.now))
        #expect(!row(provider, .ok, age: -1).standsForNow(at: Self.now))
    }

    @Test("the footer speaks for the oldest number the list shows as current")
    func theFooterSpeaksForTheOldestCurrentReading() {
        let rows = [row(.claude, .ok, age: 60), row(.codex, .ok, age: 400), row(.cursor, .ok, age: 700),
                    row(.grok, .failed(.network), age: 0, windows: 0)]
        #expect(UsagePresentations.listReadAt(rows, now: Self.now) == Self.now.addingTimeInterval(-400))
    }

    @Test("with no current number it speaks for the latest read that left one or got an answer")
    func withNoCurrentReadingTheFooterSpeaksForTheLatest() {
        let failed = row(.grok, .failed(.network), age: 0, windows: 0)
        let greyed = row(.codex, .failed(.network), age: 2400)
        #expect(UsagePresentations.listReadAt([failed, greyed], now: Self.now) == greyed.readAt)
        let answered = row(.devin, .notReporting, age: 120, windows: 0)
        #expect(UsagePresentations.listReadAt([failed, greyed, answered], now: Self.now) == answered.readAt)
        let earlier = row(.gemini, .failed(.timeout), age: 900, windows: 0)
        #expect(UsagePresentations.listReadAt([earlier, failed], now: Self.now) == failed.readAt)
        #expect(UsagePresentations.listReadAt([], now: Self.now) == nil)
    }
}

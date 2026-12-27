import Foundation
import Testing
@testable import SwitcherCore

/// Every tool's own answer, read twice through its real collector (nothing is started or sent), then the
/// speed. A fingerprint put in by hand proves nothing about what the collectors carry.
@Suite("Usage login evidence")
struct UsageLoginKeyTests {
    enum Evidence: Sendable { case fingerprint, savedAccount, none }

    /// The tools that say whose reading it is, and the ones that do not. A new tool gets a row.
    enum Source: String, CaseIterable, Sendable {
        case claudeDefault, claudeSaved, codex, copilot, cursor, devin, gemini, grok1, grok2, antigravity, openCode

        var evidence: Evidence {
            switch self {
            case .codex, .copilot, .devin: .fingerprint
            case .claudeSaved: .savedAccount
            case .claudeDefault, .cursor, .gemini, .grok1, .grok2, .antigravity, .openCode: .none
            }
        }
        /// Gemini names no length, so its limits confirm nothing.
        var hasSpeed: Bool { self != .gemini }
        /// The tools whose read holds a token to tell two sign-ins apart by (`UsageSignInMark`).
        var hasMark: Bool { [.copilot, .cursor, .gemini, .grok1, .grok2, .openCode].contains(self) }
    }

    private final class World: @unchecked Sendable {
        let home: URL
        let claude: URL
        let runner = FakeUsageRunner(), http = SpyTransport(), credentials = SpyCredentials(), cursor = FakeUsageHTTP()
        var time = Date(timeIntervalSince1970: 1_794_200_000)
        /// The next read gets no answer, though the sign-in is found as before.
        var fails = false
        /// Wednesday 2026-11-11 09:00 UTC, and a session that ends two hours from the first read.
        let week = Date(timeIntervalSince1970: 1_794_387_600), session = Date(timeIntervalSince1970: 1_794_207_200)
        let tool = URL(fileURLWithPath: "/usr/bin/true")

        init() throws {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("us-login-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(".local/bin"), withIntermediateDirectories: true)
            home = URL(fileURLWithPath: try #require(ClaudeProfileDirectory.realpathValue(folder.path)), isDirectory: true)
            claude = home.appendingPathComponent(".local/bin/claude")
            try Data("#!/bin/sh\n".utf8).write(to: claude)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        }
        deinit { try? FileManager.default.removeItem(at: home) }

        private func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
        private func file(_ path: String, _ text: String) { credentials.files[home.appendingPathComponent(path).path] = Data(text.utf8) }
        private func answer(_ lines: [String], _ outcome: UsageProcessResult.Outcome = .exited(0)) {
            runner.respond = { _ in UsageProcessResult(lines: lines, outcome: outcome) }
        }
        private func body(_ text: String) -> UsageHTTPResponse {
            UsageHTTPResponse(status: fails ? 503 : 200, body: Data(text.utf8))
        }

        /// The second Claude answer's reset is half a second later, across the minute.
        private func claudeAnswer(_ used: Int, second: Bool) -> [String] {
            let reset = second ? "2026-11-11T09:00:00.250000+00:00" : "2026-11-11T08:59:59.750000+00:00"
            return [
                #"{"type":"system","subtype":"init"}"#,
                #"{"type":"assistant","message":{"model":"<synthetic>"},"usage_report":{"rate_limits":{"limits":[{"kind":"weekly_all","group":"weekly","percent":\#(used),"resets_at":"\#(reset)","scope":null,"severity":"normal","is_active":true}]}}}"#,
                #"{"type":"result","subtype":"success","is_error":false,"result":"Current week (all models): \#(used)% used · resets Nov 11 at \#(second ? "6pm" : "5:59pm") (Asia/Seoul)"}"#,
            ]
        }

        func read(_ source: Source, used: Int, second: Bool) throws -> AccountUsage {
            let now: @Sendable () -> Date = { [time] in time }
            let managed = ClaudeManagedSettings(folder: home.appendingPathComponent("managed"), preferences: home.appendingPathComponent("preferences"))
            let left = 100 - used
            let rows: [AccountUsage]
            switch source {
            case .claudeDefault:
                answer(claudeAnswer(used, second: second), fails ? .timedOut : .stopped)
                rows = [ClaudeUsageCollector(runner: runner, home: home, managed: managed, binaryPaths: [claude],
                                             workingDirectory: home, now: now).collect()]
            case .claudeSaved:
                let profile = home.appendingPathComponent("profile", isDirectory: true)
                try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
                try Data(#"{"oauthAccount":{"accountUuid":"account-1","organizationUuid":"org-1"}}"#.utf8)
                    .write(to: profile.appendingPathComponent(".claude.json"))
                let status = #"{"loggedIn":true,"authMethod":"oauth","apiProvider":"firstParty","analyticsDisabled":false,"projectsDirectory":"\#(profile.path)/projects","configDirectory":"\#(profile.path)","email":"p@example.invalid","orgId":"org-1","orgName":"o","subscriptionType":"pro"}"#
                let usage = claudeAnswer(used, second: second), outcome: UsageProcessResult.Outcome = fails ? .timedOut : .stopped
                runner.respond = { $0.arguments.first == "auth" ? UsageProcessResult(lines: [status], outcome: .exited(0))
                    : UsageProcessResult(lines: usage, outcome: outcome) }
                rows = [try #require(ClaudeProfileUsageCollector(
                    binding: ClaudeProfileBinding(accountId: "saved-1", accountUuid: "account-1", orgUuid: "org-1", profilePath: profile.path),
                    runner: runner, home: home, managed: managed, binaryPaths: [claude],
                    excludedRoots: [home.appendingPathComponent("store", isDirectory: true)], workingDirectory: home, now: now).collect())]
            case .codex:
                answer([#"{"id":2,"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":\#(used),"windowDurationMins":10080,"resetsAt":\#(1_794_387_600 + (second ? 1 : 0))},"secondary":null,"planType":"plus"}}}"#], fails ? .timedOut : .stopped)
                let account = CodexAccount(id: "standard", kind: .standard, label: "Codex", customName: nil, defaultName: "a",
                                           home: home.path, homePath: "~/.codex",
                                           identity: CodexIdentity(mode: .chatgpt, email: "a@example.invalid", accountId: "account"),
                                           state: .signedOut, pids: [])
                rows = CodexUsageCollector(status: { CodexStatus(installed: true, version: "0.166.0", accounts: [account], found: [], hiddenCount: 0) },
                                           runner: runner, codexCLI: tool, workingDirectory: home, userHome: home,
                                           resetCredits: CodexResetCreditCache(), now: now).collect()
            case .copilot:
                answer(["gho_x"])
                http.queue = [body(#"{"login":"octocat","copilot_plan":"individual","quota_reset_date_utc":"2026-12-01T00:00:00Z","quota_snapshots":{"chat":{"has_quota":true,"unlimited":false,"percent_remaining":\#(left)}}}"#)]
                rows = CopilotUsageCollector(enabled: true, http: http, runner: runner, cli: tool, home: home, now: now).collect()
            case .cursor:
                answer(["token"])
                let status = fails ? 503 : 200
                cursor.respond = { _ in (status, Data(#"{"billingCycleStart":"1792814400000","billingCycleEnd":"1795492800000","planUsage":{"totalPercentUsed":\#(used)}}"#.utf8)) }
                rows = CursorUsageCollector(enabled: true, runner: runner, http: cursor, home: home, now: now).collect()
            case .devin:
                file(".local/share/devin/credentials.toml", #"api_key = "d1""#)
                answer(["devin 2.3.4"])
                http.queue = [body(#"{"userStatus":{"planStatus":{"planInfo":{"planName":"Pro","billingStrategy":"BILLING_STRATEGY_QUOTA"},"weeklyQuotaRemainingPercent":\#(left),"weeklyQuotaResetAtUnix":1794387600}}}"#)]
                rows = DevinUsageCollector(enabled: true, http: http, credentials: credentials, runner: runner, cli: tool,
                                           clientVersion: "1.0", home: home, now: now).collect()
            case .gemini:
                answer([#"{"serverName":"main-account","token":{"accessToken":"a","expiresAt":9999999999999}}"#])
                http.queue = [body(#"{"cloudaicompanionProject":"p"}"#),
                              body(#"{"buckets":[{"modelId":"gemini-pro","remainingFraction":\#(Double(left) / 100),"resetTime":"\#(iso(session))"}]}"#)]
                rows = GeminiUsageCollector(enabled: true, http: http, credentials: credentials, runner: runner, home: home,
                                            environment: [:], now: now).collect()
            case .grok1:
                file(".grok/auth.json", #"{"https://auth.x.ai::a":{"key":"k1","user_id":"u1"}}"#)
                http.queue = [body(#"{"config":{"creditUsagePercent":\#(used),"currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY","start":"\#(iso(week - 604_800))","end":"\#(iso(week))"}}}"#)]
                rows = GrokUsageCollector(enabled: true, http: http, credentials: credentials, runner: runner, cli: nil, home: home,
                                          environment: [:], now: now).collect()
            case .grok2:
                file(".grok/auth.json", #"{"cursor::session":{"key":"k","oidc_issuer":"https://cursor.com","refresh_token":"r"}}"#)
                answer([#"{"status":"ok","usedPercent":\#(used),"period":"weekly","resetsAt":"\#(iso(week))","plan":"Pro"}"#], fails ? .timedOut : .exited(0))
                rows = GrokUsageCollector(enabled: true, http: http, credentials: credentials, runner: runner, cli: tool, home: home,
                                          environment: [:], now: now).collect()
            case .antigravity:
                answer([#"{"status":"SUCCESS","response":"","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":\#(Double(left) / 100),"reset_time":"\#(iso(week))"},{"window":"5h","remaining_fraction":1}]}]}}}"#], fails ? .timedOut : .exited(0))
                rows = AntigravityUsageCollector(enabled: true, runner: runner, home: home, agy: tool, workingDirectory: home, now: now).collect()
            case .openCode:
                file(".local/share/opencode/auth.json", #"{"opencode-go":{"type":"api","key":"sk-1"}}"#)
                http.queue = [body(#"{"usage":{"weekly":{"percent":\#(used),"resetsAt":"\#(iso(week))"}}}"#)]
                rows = OpenCodeUsageCollector(enabled: true, http: http, credentials: credentials, home: home, now: now).collect()
            }
            #expect(rows.count == 1 && (fails ? rows.first?.state.gotNoAnswer == true : rows.first?.state == .ok),
                    "\(source): \(rows.map(\.state))")
            return try #require(rows.first)
        }
    }

    @Test("every tool has a row here", arguments: UsageProvider.allCases)
    func everyTool(tool: UsageProvider) {
        #expect(Source.allCases.contains { $0.rawValue.lowercased().hasPrefix(tool.rawValue) })
    }

    @Test("two answers through the real collector give a speed", arguments: Source.allCases)
    func speed(source: Source) throws {
        let world = try World()
        let first = try world.read(source, used: 40, second: false)
        world.time += 320
        let second = try world.read(source, used: 46, second: true)

        switch source.evidence {
        case .fingerprint: #expect(second.loginKey?.hasPrefix("login:") == true && second.loginKey == first.loginKey)
        case .savedAccount: #expect(second.loginKey == "account:saved-1" && first.loginKey == second.loginKey)
        case .none: #expect(first.loginKey == nil && second.loginKey == nil)
        }
        var tracker = UsagePaceTracker()
        tracker.update([first]); tracker.update([second])
        let speed = try #require(tracker.readings[UsagePriority.key(second, second.windows[0])])
        guard source.hasSpeed else { #expect(speed == .unknown); return }
        guard case .depleting(let at) = speed else { Issue.record("\(source): expected a speed, got \(speed)"); return }
        #expect(abs(at.timeIntervalSince(second.readAt) - 2880) < 1)  // 6 points in 320 s, 54 to go
    }

    /// A failed read has to say it too: that is the read the mark is for.
    @Test("a read made with a token carries its mark, whether or not it was answered", arguments: Source.allCases)
    func marks(source: Source) throws {
        let world = try World()
        let first = try world.read(source, used: 40, second: false), second = try world.read(source, used: 46, second: true)
        world.fails = true
        let failed = try world.read(source, used: 0, second: false)
        #expect((first.signInMark?.count == 64) == source.hasMark)
        #expect(second.signInMark == first.signInMark && failed.signInMark == first.signInMark)
        let mark = first.signInMark ?? "no mark"
        let saved = try JSONEncoder().encode(UsageSnapshot(usages: [first, failed], generatedAt: first.readAt, showEmails: true))
        #expect(!String(decoding: saved, as: UTF8.self).contains(mark))
    }

    /// Eleven minutes after the last good read the numbers are no longer current. They stay, greyed, where
    /// the failed read itself shows whose they are.
    @Test("a failed read keeps the last numbers of every tool whose sign-in can be told", arguments: Source.allCases)
    func lastNumbersStay(source: Source) throws {
        let world = try World()
        let read = try world.read(source, used: 40, second: false)
        world.fails = true
        world.time += 660
        let failed = try world.read(source, used: 0, second: false)
        let row = UsageReadMerge.merged(failed, onto: read, now: world.time)
        let known = source.hasMark || source.evidence != .none
        #expect(row.windows == (known ? read.windows : []) && row.showsLastKnown == known, "\(source)")
        #expect(row.readAt == (known ? read.readAt : failed.readAt) && row.state == failed.state)
    }

    @Test func aMarkIsTheSignInsAlone() {
        #expect(UsageSignInMark.of(.cursor, "secret") == UsageSignInMark.of(.cursor, "secret"))
        #expect(UsageSignInMark.of(.cursor, "secret") != UsageSignInMark.of(.grok, "secret"))
        #expect(UsageSignInMark.of(.opencode, "secret", "one") != UsageSignInMark.of(.opencode, "secret", "two"))
        #expect(UsageSignInMark.of(.opencode, "a|b", "") != UsageSignInMark.of(.opencode, "a", "b|"))
        #expect(!UsageSignInMark.of(.cursor, "secret").contains("secret"))
    }

    @Test("Devin: one key is one login, another key is another, and neither is written down")
    func devinKey() throws {
        func read(_ key: String?, status: Int = 200) throws -> AccountUsage {
            let http = SpyTransport(), credentials = SpyCredentials(), runner = FakeUsageRunner()
            if let key { credentials.files["/tmp/devin-home/.local/share/devin/credentials.toml"] = Data(#"api_key = "\#(key)""#.utf8) }
            runner.respond = { _ in UsageProcessResult(lines: ["devin 2.3.4"], outcome: .exited(0)) }
            http.queue = [UsageHTTPResponse(status: status, body: Data(#"{"userStatus":{"planStatus":{"planInfo":{"billingStrategy":"BILLING_STRATEGY_QUOTA"},"weeklyQuotaRemainingPercent":80,"weeklyQuotaResetAtUnix":1700900000}}}"#.utf8))]
            return try #require(DevinUsageCollector(
                enabled: true, http: http, credentials: credentials, runner: runner, cli: URL(fileURLWithPath: "/usr/bin/true"),
                clientVersion: "1.0", home: URL(fileURLWithPath: "/tmp/devin-home"), now: { Date(timeIntervalSince1970: 1_700_000_000) }).collect().first)
        }
        let one = try read("d1"), again = try read("d1"), other = try read("d2"), refused = try read("d1", status: 503)
        #expect(one.identityKey?.count == 64 && one.identityKey == again.identityKey && one.identityKey != other.identityKey)
        // A failed read still says whose it was; without a key there is nobody to name.
        #expect(refused.state == .failed(.serverError) && refused.identityKey == one.identityKey)
        let nobody = try read(nil)
        #expect(nobody.state == .unavailable(.noSignIn) && nobody.identityKey == nil)
        // Known to be the same sign-in, its last numbers stay; another key's do not. Neither is saved.
        #expect(refused.retainingWindows(from: one, now: one.readAt).windows == one.windows)
        #expect(refused.retainingWindows(from: other, now: one.readAt).windows.isEmpty)
        let saved = try JSONEncoder().encode(UsageSnapshot(usages: [one], generatedAt: one.readAt, showEmails: true))
        #expect(!String(decoding: saved, as: UTF8.self).contains(try #require(one.identityKey)))
    }
}

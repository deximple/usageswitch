import Foundation
import Testing
@testable import SwitcherCore

@Suite("Cursor usage")
struct CursorUsageTests {
    let endpoint = URL(string: "https://api.test")!
    let usagePath = "aiserver.v1.DashboardService/GetCurrentPeriodUsage"
    let planPath = "aiserver.v1.DashboardService/GetPlanInfo"

    func tempHome(_ name: String = UUID().uuidString) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("us-tests-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func collector(enabled: Bool = true, home: URL, runner: FakeUsageRunner, http: FakeUsageHTTP) -> CursorUsageCollector {
        CursorUsageCollector(enabled: enabled, runner: runner, http: http, home: home,
                             endpoint: endpoint, now: { Date(timeIntervalSince1970: 1_780_000_000) })
    }

    /// Runner that answers /usr/bin/security with a token (or "no such item"), nothing else.
    func fakeRunner(keychainToken: String?) -> FakeUsageRunner {
        let runner = FakeUsageRunner()
        runner.respond = { _ in
            if let keychainToken {
                return UsageProcessResult(lines: [keychainToken], outcome: .exited(0))
            }
            return UsageProcessResult(lines: [], outcome: .exited(44))
        }
        return runner
    }

    func fakeHTTP(usage: String?, planInfo: String? = nil, status: Int = 200) -> FakeUsageHTTP {
        let fake = FakeUsageHTTP()
        fake.respond = { url in
            if url.path.hasSuffix("GetCurrentPeriodUsage") {
                guard let usage else { return nil }
                return (status: status, body: Data(usage.utf8))
            }
            guard let planInfo else { return nil }
            return (status: 200, body: Data(planInfo.utf8))
        }
        return fake
    }

    @Test("disabled means no Keychain read and no request at all")
    func disabled() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let runner = fakeRunner(keychainToken: "tok")
        let fake = fakeHTTP(usage: UsageFixture.cursorSplit)
        #expect(collector(enabled: false, home: home, runner: runner, http: fake).collect() == [])
        #expect(runner.requests.isEmpty)
        #expect(fake.calls.isEmpty)
    }

    @Test("the token comes from /usr/bin/security first")
    func keychainToken() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let runner = fakeRunner(keychainToken: "tok-1")
        let fake = fakeHTTP(usage: UsageFixture.cursorSplit)
        let usage = collector(home: home, runner: runner, http: fake).collect().first
        #expect(usage?.state == .ok)
        let security = try #require(runner.requests.first)
        #expect(security.executable.path == "/usr/bin/security")
        #expect(security.arguments == ["find-generic-password", "-a", "cursor-user", "-s", "cursor-access-token", "-w"])
        #expect(security.timeout == 60)
    }

    @Test("falls back to ~/.cursor/auth.json when Keychain has nothing")
    func authFileFallback() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let cursor = home.appendingPathComponent(".cursor", isDirectory: true)
        try FileManager.default.createDirectory(at: cursor, withIntermediateDirectories: true)
        try Data(#"{"accessToken":"file-tok"}"#.utf8).write(to: cursor.appendingPathComponent("auth.json"))
        let runner = fakeRunner(keychainToken: nil)
        let fake = fakeHTTP(usage: UsageFixture.cursorTotalOnly)
        let usage = collector(home: home, runner: runner, http: fake).collect().first
        #expect(usage?.state == .ok)
        #expect(usage?.windows.count == 1)
    }

    @Test("no token is noSignIn; rejected credentials are sign-in rejections")
    func noSignIn() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let runner = fakeRunner(keychainToken: nil)
        var fake = fakeHTTP(usage: UsageFixture.cursorSplit)
        var usage = collector(home: home, runner: runner, http: fake).collect().first
        #expect(usage?.state == .unavailable(.noSignIn))
        #expect(fake.calls.isEmpty) // never asked: no token to send
        for code in [401, 403] {
            fake = fakeHTTP(usage: UsageFixture.cursorSplit, status: code)
            usage = collector(home: home, runner: fakeRunner(keychainToken: "tok"), http: fake).collect().first
            #expect(usage?.state == .failed(.signInRejected))
            #expect(usage?.windows.isEmpty == true)
        }
    }

    @Test("a split response reports the unscoped total and scoped Auto/API windows")
    func splitPools() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        // planInfo is supplied on purpose: GetPlanInfo must never be invoked.
        let fake = fakeHTTP(usage: UsageFixture.cursorSplit, planInfo: UsageFixture.cursorMergedPlanInfo)
        let usage = collector(home: home, runner: fakeRunner(keychainToken: "tok"), http: fake).collect().first
        #expect(usage?.state == .ok)
        let windows = try #require(usage?.windows)
        #expect(windows.map(\.scope) == [nil, CursorUsageParser.cursorModelsScope, CursorUsageParser.otherModelsScope])
        #expect(windows.map(\.usedPercent) == [30, 42.5, 7])
        #expect(windows.allSatisfy { $0.kind == .monthly })
        #expect(windows.allSatisfy { $0.durationMinutes == 43200 })
        #expect(windows.allSatisfy { $0.resetsAt == Date(timeIntervalSince1970: 1_769_817_600) })
        #expect(fake.calls.count == 1)
        #expect(fake.calls[0].absoluteString == "https://api.test/\(usagePath)")
    }

    @Test("a missing split omits only its window")
    func missingSplit() {
        let body = Data(#"{"billingCycleStart":"1767225600000","billingCycleEnd":"1769817600000","planUsage":{"autoPercentUsed":42,"totalPercentUsed":30}}"#.utf8)
        let windows = CursorUsageParser.windows(usage: body)
        #expect(windows?.map(\.scope) == [nil, CursorUsageParser.cursorModelsScope])
        #expect(windows?.map(\.usedPercent) == [30, 42])
    }

    @Test("the plan total is reported regardless of the merged hint")
    func mergedPlan() throws {
        for merged in [true, false] as [Bool?] + [nil] {
            let body = Data(UsageFixture.cursorMergedUsage.utf8)
            let windows = CursorUsageParser.windows(usage: body, merged: merged)
            #expect(windows?.count == 1)
            #expect(windows?.first?.scope == nil)
            #expect(windows?.first?.usedPercent == 61)
        }
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let fake = fakeHTTP(usage: UsageFixture.cursorMergedUsage, planInfo: UsageFixture.cursorMergedPlanInfo)
        let usage = collector(home: home, runner: fakeRunner(keychainToken: "tok"), http: fake).collect().first
        #expect(usage?.state == .ok)
        #expect(usage?.windows.count == 1)
        #expect(usage?.windows.first?.scope == nil)
        #expect(usage?.windows.first?.usedPercent == 61)
        #expect(fake.calls.count == 1)
    }

    @Test("split values without a total yield nothing — no sum, no inferred pool")
    func splitOnlyNoTotal() throws {
        for total in ["", #""totalPercentUsed":null"#] {
            let plan = #"{"autoPercentUsed":42,"apiPercentUsed":7"#
                + (total.isEmpty ? "" : ",\(total)") + "}"
            let body = Data(#"{"billingCycleStart":"1767225600000","billingCycleEnd":"1769817600000","planUsage":\#(plan)}"#.utf8)
            // Structurally valid JSON — the nil below is semantic, not decode failure.
            #expect(try JSONSerialization.jsonObject(with: body) as? [String: Any] != nil)
            #expect(CursorUsageParser.windows(usage: body, merged: nil) == nil)
            #expect(CursorUsageParser.windows(usage: body, merged: true) == nil)
        }
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let splitOnly = #"{"billingCycleStart":"1767225600000","billingCycleEnd":"1769817600000","planUsage":{"autoPercentUsed":42,"apiPercentUsed":7}}"#
        let fake = fakeHTTP(usage: splitOnly)
        let usage = collector(home: home, runner: fakeRunner(keychainToken: "tok"), http: fake).collect().first
        #expect(usage?.state == .notReporting)
        #expect(usage?.windows.isEmpty == true)
    }

    @Test("collected Cursor usage snapshots the total and scoped Auto/API windows")
    func snapshotWindows() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let fake = fakeHTTP(usage: UsageFixture.cursorSplit)
        let usage = try #require(collector(home: home, runner: fakeRunner(keychainToken: "tok"), http: fake).collect().first)
        let p = UsageAccountPresentation(usage: usage, name: usage.label, email: nil,
                                         environment: .cli, login: .unknown,
                                         badgeActive: false, owner: nil)
        let snap = UsageSnapshot(presentations: [p], generatedAt: usage.readAt)
        let account = snap.accounts[0]
        #expect(account.id == "cursor:cursor" && account.provider == "cursor")
        #expect(account.windows.map(\.scope) == [nil, CursorUsageParser.cursorModelsScope, CursorUsageParser.otherModelsScope])
        #expect(account.windows.map(\.usedPercent) == [30, 42.5, 7])
        #expect(account.windows[0].leftPercent == 70)
    }

    @Test("a reversed billing cycle gives no duration but keeps the reset")
    func reversedCycle() {
        let body = Data(#"{"billingCycleStart":"1769817600000","billingCycleEnd":"1767225600000","planUsage":{"totalPercentUsed":50}}"#.utf8)
        let windows = CursorUsageParser.windows(usage: body, merged: nil)
        #expect(windows?.count == 1)
        #expect(windows?.first?.durationMinutes == nil)
        #expect(windows?.first?.resetsAt == Date(timeIntervalSince1970: 1_767_225_600))
    }

    @Test("int64-extreme billing cycles reject rather than trap on overflow")
    func billingOverflow() throws {
        func body(_ start: String?, _ end: String?) -> Data {
            var fields = ""
            if let start { fields += #""billingCycleStart":"\#(start)""# }
            if let end { fields += (fields.isEmpty ? "" : ",") + #""billingCycleEnd":"\#(end)""# }
            return Data(#"{\#(fields),"planUsage":{"totalPercentUsed":30}}"#.utf8)
        }
        // Structurally valid JSON with legal int64 strings — arithmetic overflow
        // must reject the whole reading, never crash or invent a duration.
        let extreme = body("-9223372036854775808", "9223372036854775807")
        #expect(try JSONSerialization.jsonObject(with: extreme) as? [String: Any] != nil)
        #expect(CursorUsageParser.windows(usage: extreme, merged: nil) == nil)
        // Reverse extremes overflow identically.
        let reverse = body("9223372036854775807", "-9223372036854775808")
        #expect(try JSONSerialization.jsonObject(with: reverse) as? [String: Any] != nil)
        #expect(CursorUsageParser.windows(usage: reverse, merged: nil) == nil)
        // Missing boundary fields stay non-fatal: no duration, reset only when end exists.
        let noStart = body(nil, "1769817600000")
        #expect(CursorUsageParser.windows(usage: noStart, merged: nil)?.first?.durationMinutes == nil)
        #expect(CursorUsageParser.windows(usage: noStart, merged: nil)?.first?.resetsAt == Date(timeIntervalSince1970: 1_769_817_600))
        let noEnd = body("1767225600000", nil)
        #expect(CursorUsageParser.windows(usage: noEnd, merged: nil)?.first?.durationMinutes == nil)
        #expect(CursorUsageParser.windows(usage: noEnd, merged: nil)?.first?.resetsAt == nil)
        // A normal cycle still reports duration + reset (existing behavior).
        let normal = body("1767225600000", "1769817600000")
        #expect(CursorUsageParser.windows(usage: normal, merged: nil)?.first?.durationMinutes == 43200)
    }

    @Test("no percentages reported is notReporting")
    func none() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let fake = fakeHTTP(usage: UsageFixture.cursorNoPercentages)
        let usage = collector(home: home, runner: fakeRunner(keychainToken: "tok"), http: fake).collect().first
        #expect(usage?.state == .notReporting)
    }

    // MARK: - Nonfinite/malformed percentage rejection

    /// Synthetic payloads only — a planUsage body builder that lets one field hold
    /// any raw JSON value while the other two stay valid.
    private func usageBody(field: String, rawValue: String) -> Data {
        var parts = ["autoPercentUsed": "42", "apiPercentUsed": "7", "totalPercentUsed": "30"]
        parts[field] = rawValue
        let plan = parts.map { "\"\($0.key)\":\($0.value)" }.joined(separator: ",")
        return Data(#"{"billingCycleStart":"1767225600000","billingCycleEnd":"1769817600000","planUsage":{\#(plan)}}"#.utf8)
    }

    @Test("invalid scoped fields are omitted without hiding the total")
    func malformedPercentages() {
        let bad = [#""NaN""#, #""nan""#, #""Infinity""#, #""-Infinity""#, #""inf""#,
                   #""1e999""#, #""-1e999""#, "true", "false", "{}", "[]"]
        for field in ["autoPercentUsed", "apiPercentUsed", "totalPercentUsed"] {
            for value in bad {
                let body = usageBody(field: field, rawValue: value)
                let windows = CursorUsageParser.windows(usage: body, merged: nil)
                if field == "totalPercentUsed" {
                    #expect(windows == nil, "\(field)=\(value)")
                } else {
                    let expectedScopes: [String?] = field == "autoPercentUsed" ? [nil, CursorUsageParser.otherModelsScope] : [nil, CursorUsageParser.cursorModelsScope]
                    let expectedPercentages = field == "autoPercentUsed" ? [30.0, 7.0] : [30.0, 42.0]
                    #expect(windows?.map(\.scope) == expectedScopes, "\(field)=\(value)")
                    #expect(windows?.map(\.usedPercent) == expectedPercentages, "\(field)=\(value)")
                }
                #expect(CursorUsageParser.windows(usage: body, merged: false) == windows,
                        "\(field)=\(value)")
                #expect(CursorUsageParser.windows(usage: body, merged: true) == windows,
                        "\(field)=\(value)")
            }
        }
    }

    @Test("missing, null and finite percentages still parse; out-of-range is a schema change")
    func validPercentages() {
        func body(_ plan: String) -> Data {
            Data(#"{"billingCycleStart":"1767225600000","billingCycleEnd":"1769817600000","planUsage":{\#(plan)}}"#.utf8)
        }
        // A null split behaves like a missing field while the total still reports.
        let nullSplit = body(#""autoPercentUsed":42,"apiPercentUsed":null,"totalPercentUsed":30"#)
        #expect(CursorUsageParser.windows(usage: nullSplit, merged: nil)?.map(\.scope) == [nil, CursorUsageParser.cursorModelsScope])
        #expect(CursorUsageParser.windows(usage: nullSplit, merged: nil)?.map(\.usedPercent) == [30, 42])
        // Boundaries and numeric strings/fractions pass through unchanged.
        let edges = body(#""autoPercentUsed":0,"apiPercentUsed":"55.5","totalPercentUsed":100"#)
        #expect(CursorUsageParser.windows(usage: edges, merged: nil)?.map(\.usedPercent) == [100, 0, 55.5])
        // Out-of-range percentages are a schema change: nothing is shown (audit B-11).
        let clampedBody = body(#""autoPercentUsed":-5,"apiPercentUsed":7,"totalPercentUsed":105"#)
        #expect(CursorUsageParser.windows(usage: clampedBody, merged: nil) == nil)
        let clampedLow = body(#""totalPercentUsed":-5"#)
        #expect(CursorUsageParser.windows(usage: clampedLow, merged: nil) == nil)
        let mergedClamped = body(#""autoPercentUsed":-5,"apiPercentUsed":7,"totalPercentUsed":"105""#)
        #expect(CursorUsageParser.windows(usage: mergedClamped, merged: true) == nil)
        // ...and the collector reports it as a changed response, not as "no usage".
        #expect(CursorUsageParser.hasOutOfRangePercent(usage: clampedBody))
        #expect(CursorUsageParser.hasOutOfRangePercent(usage: clampedLow))
        #expect(!CursorUsageParser.hasOutOfRangePercent(usage: edges))
        #expect(!CursorUsageParser.hasOutOfRangePercent(usage: Data(#"{"other":1}"#.utf8)))
    }

    @Test("an invalid Auto value omits that window but keeps the total and API")
    func malformedCollector() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let badUsage = #"{"billingCycleStart":"1767225600000","billingCycleEnd":"1769817600000","planUsage":{"autoPercentUsed":"NaN","apiPercentUsed":7,"totalPercentUsed":30}}"#
        // Prove the payload is structurally valid JSON — the rejection below is
        // the percentage validation, not a decode failure.
        #expect(try JSONSerialization.jsonObject(with: Data(badUsage.utf8)) as? [String: Any] != nil)
        let fake = fakeHTTP(usage: badUsage)
        let usage = collector(home: home, runner: fakeRunner(keychainToken: "tok"), http: fake).collect().first
        #expect(usage?.state == .ok)
        #expect(usage?.windows.map(\.scope) == [nil, CursorUsageParser.otherModelsScope])
        #expect(usage?.windows.map(\.usedPercent) == [30, 7])
    }

    @Test("a server error and a dead connection are told apart")
    func network() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        var fake = fakeHTTP(usage: UsageFixture.cursorSplit, status: 500)
        var usage = collector(home: home, runner: fakeRunner(keychainToken: "tok"), http: fake).collect().first
        #expect(usage?.state == .failed(.serverError))
        fake = fakeHTTP(usage: nil) // no response at all
        usage = collector(home: home, runner: fakeRunner(keychainToken: "tok"), http: fake).collect().first
        #expect(usage?.state == .failed(.network))
    }

    /// Cursor answered, so this is not "couldn't reach the service" — and not a read to repeat
    /// early after the Mac wakes.
    @Test("HTTP 429 is a rate limit, not a network failure")
    func rateLimited() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let fake = fakeHTTP(usage: UsageFixture.cursorSplit, status: 429)
        let usage = collector(home: home, runner: fakeRunner(keychainToken: "tok"), http: fake).collect().first
        #expect(usage?.state == .failed(.rateLimited))
        #expect(usage?.windows.isEmpty == true)
        let woke = Date()
        let recovery = UsageWakeRecovery().waking(at: woke, usages: [])
        let regular = woke.addingTimeInterval(300)
        #expect(recovery.nextRead(scheduled: regular, usages: [try #require(usage)], now: woke).at == regular)
    }
}

@Suite("Cursor pin key migration")
struct CursorPinMigrationTests {
    @Test("legacy Auto/API pins map to dashboard pool names; others untouched; dedupes")
    func mapping() {
        let settings = SwitcherSettings(usagePins: [
            "cursor:cursor/monthly/Auto",
            "cursor:cursor/monthly/API",
            "codex:standard/monthly/API",
            "cursor:cursor/monthly/Cursor Models",
            "cursor:cursor/weekly/Auto",
        ])
        #expect(settings.effectiveUsagePins == [
            "cursor:cursor/monthly/Cursor Models",
            "cursor:cursor/monthly/Other Models",
            "codex:standard/monthly/API",
            "cursor:cursor/weekly/Cursor Models",
        ])
    }
}

extension CursorUsageTests {
    /// A call counter the `@Sendable` fake-runner closures can bump.
    final class ReadCount: @unchecked Sendable {
        private var count = 0
        private let lock = NSLock()
        var value: Int { lock.lock(); defer { lock.unlock() }; return count }
        func next() -> Int { lock.lock(); defer { lock.unlock() }; count += 1; return count }
    }

    private func jwt(_ payload: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: payload)
        let b64 = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "h.\(b64).s"
    }

    private func collect(_ token: String) throws -> (state: UsageState?, calls: Int) {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let runner = fakeRunner(keychainToken: token)
        let http = fakeHTTP(usage: UsageFixture.cursorSplit)
        let state = collector(home: home, runner: runner, http: http).collect().first?.state
        return (state, http.calls.count)
    }

    @Test("expired JWT reports signInExpired and sends no request")
    func expired() throws {
        let (state, calls) = try collect(jwt(["exp": 1_779_999_000]))
        #expect(state == .unavailable(.signInExpired))
        #expect(calls == 0)
    }

    @Test("JWT expiring within 60s reports signInExpired, no request")
    func nearExpiry() throws {
        let (state, calls) = try collect(jwt(["exp": 1_780_000_030]))
        #expect(state == .unavailable(.signInExpired))
        #expect(calls == 0)
    }

    @Test("JWT expiring in 10 minutes still sends the request")
    func fresh() throws {
        let (state, calls) = try collect(jwt(["exp": 1_780_000_600]))
        #expect(state == .ok)
        #expect(calls == 1)
    }

    @Test("non-JWT, garbage payload, and exp-less payload all send the request")
    func passThrough() throws {
        for token in ["tok", "a.!!!.b", try jwt(["sub": "x"])] {
            let (_, calls) = try collect(token)
            #expect(calls == 1)
        }
    }

    @Test("an expired JWT runs cursor-agent status once and uses the renewed token")
    func refreshRenews() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let expired = try jwt(["exp": 1_779_999_000])
        let renewed = try jwt(["exp": 1_780_000_600])
        let agent = home.appendingPathComponent("cursor-agent") // never exec'd — runner is fake
        let runner = FakeUsageRunner()
        let keychainReads = ReadCount()
        runner.respond = { request in
            if request.executable.lastPathComponent == "cursor-agent" {
                return UsageProcessResult(lines: ["logged in"], outcome: .exited(0))
            }
            return UsageProcessResult(lines: [keychainReads.next() == 1 ? expired : renewed],
                                      outcome: .exited(0))
        }
        let http = fakeHTTP(usage: UsageFixture.cursorSplit)
        let collector = CursorUsageCollector(enabled: true, runner: runner, http: http,
                                             home: home, endpoint: endpoint,
                                             now: { Date(timeIntervalSince1970: 1_780_000_000) },
                                             cursorAgent: agent)
        let row = collector.collect().first
        #expect(row?.state == .ok && row?.signInMark == UsageSignInMark.of(.cursor, renewed))
        #expect(http.calls.count == 1)
        #expect(keychainReads.value == 2)
        #expect(runner.requests.contains {
            $0.executable == agent && $0.arguments == ["status"]
        })
    }

    @Test("an expired JWT that stays expired after status still reports signInExpired")
    func refreshStillExpired() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let expired = try jwt(["exp": 1_779_999_000])
        let agent = home.appendingPathComponent("cursor-agent")
        let runner = FakeUsageRunner()
        runner.respond = { request in
            if request.executable.lastPathComponent == "cursor-agent" {
                return UsageProcessResult(lines: ["logged in"], outcome: .exited(0))
            }
            return UsageProcessResult(lines: [expired], outcome: .exited(0))
        }
        let http = fakeHTTP(usage: UsageFixture.cursorSplit)
        let collector = CursorUsageCollector(enabled: true, runner: runner, http: http,
                                             home: home, endpoint: endpoint,
                                             now: { Date(timeIntervalSince1970: 1_780_000_000) },
                                             cursorAgent: agent)
        let state = collector.collect().first?.state
        #expect(state == .unavailable(.signInExpired))
        #expect(http.calls.isEmpty)
        #expect(runner.requests.filter { $0.executable == agent }.count == 1)
    }
}

/// `cursor-agent status` runs once for an expired token. A sign-in it cannot renew (an API key)
/// must not run it again on every refresh.
extension CursorUsageTests {
    /// The Keychain answer: a test replaces it between refreshes, and the fake
    /// `cursor-agent status` replaces it with `afterStatus` when one is set.
    final class StoredToken: @unchecked Sendable {
        private let lock = NSLock()
        private var token: String
        private var afterStatus: String?

        init(_ token: String, afterStatus: String? = nil) {
            self.token = token
            self.afterStatus = afterStatus
        }

        var value: String { lock.lock(); defer { lock.unlock() }; return token }

        func set(_ token: String, afterStatus: String? = nil) {
            lock.lock()
            self.token = token
            self.afterStatus = afterStatus
            lock.unlock()
        }

        func statusRan() {
            lock.lock()
            if let afterStatus { token = afterStatus }
            afterStatus = nil
            lock.unlock()
        }
    }

    private static let clock: TimeInterval = 1_780_000_000

    private func agentRunner(_ stored: StoredToken) -> FakeUsageRunner {
        let runner = FakeUsageRunner()
        runner.respond = { request in
            if request.executable.lastPathComponent == "cursor-agent" {
                stored.statusRan()
                return UsageProcessResult(lines: ["logged in"], outcome: .exited(0))
            }
            return UsageProcessResult(lines: [stored.value], outcome: .exited(0))
        }
        return runner
    }

    /// The app builds a collector per refresh; only the cache outlives it.
    private func agentCollector(home: URL, runner: FakeUsageRunner, http: FakeUsageHTTP,
                                at seconds: TimeInterval = clock,
                                renewalAttempts: CursorRenewalAttemptCache) -> CursorUsageCollector {
        CursorUsageCollector(enabled: true, runner: runner, http: http, home: home, endpoint: endpoint,
                             now: { Date(timeIntervalSince1970: seconds) },
                             cursorAgent: home.appendingPathComponent("cursor-agent"),
                             renewalAttempts: renewalAttempts)
    }

    private func statusRuns(_ runner: FakeUsageRunner) -> Int {
        runner.requests.filter { $0.executable.lastPathComponent == "cursor-agent" }.count
    }

    @Test("an expired token that status left in place is not tried again on the next refresh")
    func refreshNotRepeatedForTheSameToken() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let runner = agentRunner(StoredToken(try jwt(["exp": Self.clock - 1000])))
        let http = fakeHTTP(usage: UsageFixture.cursorSplit)
        let attempts = CursorRenewalAttemptCache()

        let first = agentCollector(home: home, runner: runner, http: http, renewalAttempts: attempts)
            .collect().first?.state
        let second = agentCollector(home: home, runner: runner, http: http, at: Self.clock + 300,
                                    renewalAttempts: attempts).collect().first?.state

        #expect(first == .unavailable(.signInExpired))
        #expect(second == .unavailable(.signInExpired))
        #expect(statusRuns(runner) == 1)
        #expect(http.calls.isEmpty)
    }

    @Test("a status run that did not finish cleanly is no verdict: the same token is tried again",
          arguments: [UsageProcessResult.Outcome.timedOut, .failedToStart, .exited(1)])
    func aFailedStatusRunIsTriedAgain(_ outcome: UsageProcessResult.Outcome) throws {
        // Offline or a hung CLI must not leave a renewable browser sign-in marked expired for good.
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let stored = StoredToken(try jwt(["exp": Self.clock - 1000]))
        let runner = FakeUsageRunner()
        runner.respond = { request in
            if request.executable.lastPathComponent == "cursor-agent" {
                return UsageProcessResult(lines: [], outcome: outcome)
            }
            return UsageProcessResult(lines: [stored.value], outcome: .exited(0))
        }
        let http = fakeHTTP(usage: UsageFixture.cursorSplit)
        let attempts = CursorRenewalAttemptCache()

        let first = agentCollector(home: home, runner: runner, http: http, renewalAttempts: attempts)
            .collect().first?.state
        let second = agentCollector(home: home, runner: runner, http: http, at: Self.clock + 300,
                                    renewalAttempts: attempts).collect().first?.state

        // A run that timed out is a read that got no answer; any other ending leaves the token
        // as it is, expired.
        let expected: UsageState = outcome == .timedOut ? .failed(.timeout) : .unavailable(.signInExpired)
        #expect(first == expected)
        #expect(second == expected)
        #expect(statusRuns(runner) == 2)
    }

    @Test("a Keychain that stops answering after the renewal is not an expired sign-in",
          arguments: [UsageProcessResult.Outcome.exited(51), .timedOut])
    func theRenewedTokenCannotBeRead(_ outcome: UsageProcessResult.Outcome) throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".cursor"), withIntermediateDirectories: true)
        try Data(#"{"accessToken":"file-tok"}"#.utf8).write(to: home.appendingPathComponent(".cursor/auth.json"))
        let expired = try jwt(["exp": Self.clock - 1000])
        let runner = FakeUsageRunner()
        let keychainReads = ReadCount()
        runner.respond = { request in
            guard request.executable.lastPathComponent != "cursor-agent" else { return UsageProcessResult(lines: [], outcome: .exited(0)) }
            return keychainReads.next() == 1 ? UsageProcessResult(lines: [expired], outcome: .exited(0))
                : UsageProcessResult(lines: [], outcome: outcome)
        }
        let http = fakeHTTP(usage: UsageFixture.cursorSplit)
        let row = agentCollector(home: home, runner: runner, http: http,
                                 renewalAttempts: CursorRenewalAttemptCache()).collect().first
        #expect(row?.state == .failed(.credentialUnreadable))
        // Whose it is was read before the renewal.
        #expect(row?.signInMark == UsageSignInMark.of(.cursor, expired))
        #expect(statusRuns(runner) == 1 && http.calls.isEmpty)
    }

    @Test("after waking, a renewal that timed out is read again soon; a token status left expired is not")
    func renewalAfterWaking() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let stored = StoredToken(try jwt(["exp": Self.clock - 1000]))
        let http = fakeHTTP(usage: UsageFixture.cursorSplit)
        func row(status outcome: UsageProcessResult.Outcome) throws -> AccountUsage {
            let runner = FakeUsageRunner()
            runner.respond = { request in
                request.executable.lastPathComponent == "cursor-agent"
                    ? UsageProcessResult(lines: [], outcome: outcome)
                    : UsageProcessResult(lines: [stored.value], outcome: .exited(0))
            }
            return try #require(agentCollector(home: home, runner: runner, http: http,
                                               renewalAttempts: CursorRenewalAttemptCache()).collect().first)
        }
        // The Cursor row had numbers when the Mac woke; the token ran out during the sleep.
        let woke = Date(timeIntervalSince1970: Self.clock)
        let before = AccountUsage(id: CursorUsageCollector.rowID, provider: .cursor,
                                  accountRef: CursorUsageCollector.rowAccountRef, label: "Cursor", plan: nil,
                                  windows: [], state: .ok, readAt: woke, toolVersion: nil)
        let recovery = UsageWakeRecovery().waking(at: woke, usages: [before])
        let regular = woke.addingTimeInterval(300)
        let offline = try row(status: .timedOut)
        let expired = try row(status: .exited(0))
        #expect(offline.state == .failed(.timeout))
        #expect(expired.state == .unavailable(.signInExpired))
        #expect(recovery.nextRead(scheduled: regular, usages: [offline], now: woke).at
                == woke.addingTimeInterval(30))
        #expect(recovery.nextRead(scheduled: regular, usages: [expired], now: woke).at == regular)
    }

    @Test("one collector asked twice runs status once")
    func refreshNotRepeatedByTheSameCollector() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let runner = agentRunner(StoredToken(try jwt(["exp": Self.clock - 1000])))
        let http = fakeHTTP(usage: UsageFixture.cursorSplit)
        let collector = CursorUsageCollector(enabled: true, runner: runner, http: http, home: home,
                                             endpoint: endpoint,
                                             now: { Date(timeIntervalSince1970: Self.clock) },
                                             cursorAgent: home.appendingPathComponent("cursor-agent"))
        #expect(collector.collect().first?.state == .unavailable(.signInExpired))
        #expect(collector.collect().first?.state == .unavailable(.signInExpired))
        #expect(statusRuns(runner) == 1)
    }

    @Test("a different expired token gets its own try; a valid one is used as usual")
    func refreshTriedAgainForANewToken() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let stored = StoredToken(try jwt(["exp": Self.clock - 1000]))
        let runner = agentRunner(stored)
        let http = fakeHTTP(usage: UsageFixture.cursorSplit)
        let attempts = CursorRenewalAttemptCache()
        func collect() -> UsageState? {
            agentCollector(home: home, runner: runner, http: http, renewalAttempts: attempts)
                .collect().first?.state
        }

        #expect(collect() == .unavailable(.signInExpired))
        #expect(collect() == .unavailable(.signInExpired))
        #expect(statusRuns(runner) == 1)

        // Another sign-in that has also expired (a new API-key login an hour later).
        stored.set(try jwt(["exp": Self.clock - 500]))
        #expect(collect() == .unavailable(.signInExpired))
        #expect(collect() == .unavailable(.signInExpired))
        #expect(statusRuns(runner) == 2)

        // `cursor-agent login`: a valid token needs no status run.
        stored.set(try jwt(["exp": Self.clock + 600]))
        #expect(collect() == .ok)
        #expect(statusRuns(runner) == 2)
        #expect(http.calls.count == 1)
    }

    @Test("a renewed sign-in leaves nothing remembered")
    func renewalIsNotHeldBack() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let expired = try jwt(["exp": Self.clock - 1000])
        let renewed = try jwt(["exp": Self.clock + 600])
        let stored = StoredToken(expired, afterStatus: renewed)
        let runner = agentRunner(stored)
        let http = fakeHTTP(usage: UsageFixture.cursorSplit)
        let attempts = CursorRenewalAttemptCache()
        func collect() -> UsageState? {
            agentCollector(home: home, runner: runner, http: http, renewalAttempts: attempts)
                .collect().first?.state
        }

        #expect(collect() == .ok)
        #expect(statusRuns(runner) == 1)
        // The token status renewed is not held against it if it is ever seen expired again.
        stored.set(expired, afterStatus: renewed)
        #expect(collect() == .ok)
        #expect(statusRuns(runner) == 2)
        #expect(http.calls.count == 2)
    }

    @Test("a token tried inside its last minute is tried once more after it has expired")
    func nearExpiryTryIsNotTheLastOne() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let runner = agentRunner(StoredToken(try jwt(["exp": Self.clock + 30])))
        let http = fakeHTTP(usage: UsageFixture.cursorSplit)
        let attempts = CursorRenewalAttemptCache()
        func collect(at seconds: TimeInterval) -> UsageState? {
            agentCollector(home: home, runner: runner, http: http, at: seconds, renewalAttempts: attempts)
                .collect().first?.state
        }

        // cursor-agent may not renew a token that has not expired yet.
        #expect(collect(at: Self.clock) == .unavailable(.signInExpired))
        #expect(statusRuns(runner) == 1)
        #expect(collect(at: Self.clock + 300) == .unavailable(.signInExpired))
        #expect(statusRuns(runner) == 2)
        #expect(collect(at: Self.clock + 600) == .unavailable(.signInExpired))
        #expect(statusRuns(runner) == 2)
        #expect(http.calls.isEmpty)
    }

    @Test("clearing the cache (consent withdrawn) forgets the token")
    func clearedCacheTriesAgain() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let runner = agentRunner(StoredToken(try jwt(["exp": Self.clock - 1000])))
        let http = fakeHTTP(usage: UsageFixture.cursorSplit)
        let attempts = CursorRenewalAttemptCache()
        func collect() -> UsageState? {
            agentCollector(home: home, runner: runner, http: http, renewalAttempts: attempts)
                .collect().first?.state
        }

        #expect(collect() == .unavailable(.signInExpired))
        attempts.clear()
        #expect(collect() == .unavailable(.signInExpired))
        #expect(statusRuns(runner) == 2)
    }

    @Test("without cursor-agent nothing is remembered, so installing it later still gets a try")
    func noAgentRemembersNothing() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let runner = agentRunner(StoredToken(try jwt(["exp": Self.clock - 1000])))
        let http = fakeHTTP(usage: UsageFixture.cursorSplit)
        let attempts = CursorRenewalAttemptCache()
        let withoutAgent = CursorUsageCollector(enabled: true, runner: runner, http: http, home: home,
                                                endpoint: endpoint,
                                                now: { Date(timeIntervalSince1970: Self.clock) },
                                                renewalAttempts: attempts)

        #expect(withoutAgent.collect().first?.state == .unavailable(.signInExpired))
        #expect(statusRuns(runner) == 0)
        let state = agentCollector(home: home, runner: runner, http: http, renewalAttempts: attempts)
            .collect().first?.state
        #expect(state == .unavailable(.signInExpired))
        #expect(statusRuns(runner) == 1)
    }
}

import Foundation
import SQLite3
import Testing
@testable import SwitcherCore

/// Spy transport: records every request, replays queued responses, never touches a network.
final class SpyTransport: UsageHTTPTransport, @unchecked Sendable {
    var requests: [UsageHTTPRequest] = []
    var queue: [UsageHTTPResponse?] = []
    func send(_ request: UsageHTTPRequest) -> UsageHTTPResponse? {
        requests.append(request)
        return queue.isEmpty ? nil : queue.removeFirst()
    }
}

/// Spy credential reader: counts reads, serves synthetic files only.
final class SpyCredentials: UsageCredentialReading, @unchecked Sendable {
    var files: [String: Data] = [:]
    var reads = 0
    func read(_ url: URL) -> Data? { reads += 1; return files[url.path] }
}

/// The service refused the sign-in: the row has no numbers, and those another sign-in left under the same
/// id five minutes ago — still good for a day — do not come back on it.
private func expectRejectedKeepsNoOtherSignIn(_ reading: AccountUsage?) {
    #expect(reading?.state == .failed(.signInRejected))
    #expect(reading?.windows.isEmpty == true)
    guard let reading else { return }
    let now = reading.readAt
    let previous = AccountUsage(id: reading.id, provider: reading.provider,
        accountRef: reading.accountRef, label: reading.label, plan: reading.plan,
        windows: [UsageWindow(scope: nil, durationMinutes: 10080, usedPercent: 50, resetsAt: now.addingTimeInterval(86_400))],
        state: .ok, readAt: now.addingTimeInterval(-300), toolVersion: reading.toolVersion,
        authentication: .subscription, identityKey: "another sign-in")
    #expect(reading.retainingWindows(from: previous, now: now).windows.isEmpty)
}

/// Counts every request the session would send (audit B-13).
private final class CountingURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var count = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.count += 1
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!,
            statusCode: 200, httpVersion: nil, headerFields: ["Content-Length": "2"])!,
            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("ok".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite("HTTP transport")
struct UsageTransportTests {
    @Test("non-https and disallowed hosts never reach the network")
    func allowlist() {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CountingURLProtocol.self]
        CountingURLProtocol.count = 0
        let t = SystemUsageHTTPTransport(configuration: config)
        // Exactly the nine sanctioned hosts.
        #expect(SystemUsageHTTPTransport.allowedHosts.count == 9)
        // Each rejected request must die in the guard — zero URL traffic.
        let rejections: [UsageHTTPRequest] = [
            UsageHTTPRequest(url: URL(string: "http://api2.cursor.sh/x")!, method: .get, timeout: 1),
            UsageHTTPRequest(url: URL(string: "https://api.test/x")!, method: .get, timeout: 1),
            UsageHTTPRequest(url: URL(string: "https://api2.cursor.sh.evil.test/x")!, method: .get, timeout: 1),
            UsageHTTPRequest(url: URL(string: "https://user:pw@api2.cursor.sh/x")!, method: .get, timeout: 1),
            UsageHTTPRequest(url: URL(string: "https://api2.cursor.sh:8443/x")!, method: .get, timeout: 1),
            UsageHTTPRequest(url: URL(string: "https://api2.cursor.sh/x")!, method: .get,
                             headers: ["X-Test": "a\rb"], timeout: 1),
            UsageHTTPRequest(url: URL(string: "https://api2.cursor.sh/x")!, method: .get, timeout: 0),
            UsageHTTPRequest(url: URL(string: "https://api2.cursor.sh/x")!, method: .get,
                             timeout: .nan),
        ]
        for (index, request) in rejections.enumerated() {
            #expect(t.send(request) == nil, "rejection case \(index) must return nil")
        }
        #expect(CountingURLProtocol.count == 0)
        // An allowed host reaches the session exactly once.
        _ = t.send(UsageHTTPRequest(url: URL(string: "https://api2.cursor.sh/x")!,
                                    method: .get, timeout: 2))
        #expect(CountingURLProtocol.count == 1)
    }

    @Test("Google OAuth token endpoint is allowlisted for Antigravity")
    func antigravityTokenHost() {
        #expect(SystemUsageHTTPTransport.allowedHosts.contains("oauth2.googleapis.com"))
    }

    @Test("GitHub API host is allowlisted for Copilot")
    func copilotHost() {
        #expect(SystemUsageHTTPTransport.allowedHosts.contains("api.github.com"))
    }

    @Test("vendor billing hosts are allowlisted for admin cost reads")
    func billingHosts() {
        #expect(SystemUsageHTTPTransport.allowedHosts.contains("api.anthropic.com"))
        #expect(SystemUsageHTTPTransport.allowedHosts.contains("api.openai.com"))
    }
}

@Suite("Grok adapter")
struct GrokAdapterTests {
    private let home = URL(fileURLWithPath: "/tmp/grok-home")
    private func collector(_ http: SpyTransport, _ creds: SpyCredentials,
                           enabled: Bool = true) -> GrokUsageCollector {
        GrokUsageCollector(enabled: enabled, http: http, credentials: creds,
                           home: home, now: { Date(timeIntervalSince1970: 1_700_000_000) })
    }
    private var authJSON: String {
        #"{"https://auth.x.ai":{"key":"k1","user_id":"u1","expires_at":"2999-01-01T00:00:00Z"}}"#
    }

    @Test("disabled does zero reads and zero requests")
    func disabled() {
        let http = SpyTransport(); let creds = SpyCredentials()
        #expect(collector(http, creds, enabled: false).collect().isEmpty)
        #expect(creds.reads == 0 && http.requests.isEmpty)
    }

    @Test("happy path sends exact request and parses percentage + weekly period")
    func happy() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/grok-home/.grok/auth.json"] = authJSON.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: 200, body: #"{"config":{"creditUsagePercent":40,"currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY","end":"2023-11-20T00:00:00Z"},"subscriptionTier":"x"}}"#.data(using: .utf8)!)]
        let rows = collector(http, creds).collect()
        #expect(rows.count == 1 && rows[0].state == .ok)
        #expect(rows[0].windows.first?.usedPercent == 40)
        #expect(http.requests.first?.url.host == "cli-chat-proxy.grok.com")
        #expect(http.requests.first?.method == .get)
        #expect(http.requests.first?.headers["Authorization"] == "Bearer k1")
        #expect(http.requests.first?.headers["x-userid"] == "u1")
    }

    @Test("money-only response is notReporting, never healthy zero")
    func moneyOnly() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/grok-home/.grok/auth.json"] = authJSON.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: 200, body: #"{"config":{"monthlyLimit":25,"used":4}}"#.data(using: .utf8)!)]
        #expect(collector(http, creds).collect().first?.state == .notReporting)
    }

    @Test("untrusted auth origin supplies no token")
    func untrusted() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/grok-home/.grok/auth.json"] = #"{"https://evil.example":{"key":"k1"}}"#.data(using: .utf8)
        let rows = collector(http, creds).collect()
        #expect(rows.count == 1 && rows[0].state == .unavailable(.noSignIn))
        #expect(http.requests.isEmpty)
    }

    @Test("expired token is sign-in, not refreshed")
    func expired() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/grok-home/.grok/auth.json"] = #"{"https://auth.x.ai":{"key":"k1","expires_at":"2020-01-01T00:00:00Z"}}"#.data(using: .utf8)
        #expect(collector(http, creds).collect().first?.state == .unavailable(.signInExpired))
        #expect(http.requests.isEmpty)
    }

    @Test("missing local credential is noSignIn")
    func missingCredential() {
        let http = SpyTransport(); let creds = SpyCredentials()
        #expect(collector(http, creds).collect().first?.state == .unavailable(.noSignIn))
        #expect(http.requests.isEmpty)
    }

    @Test("server 401 and 403 reject a present credential", arguments: [401, 403])
    func rejectedCredential(status: Int) {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/grok-home/.grok/auth.json"] = authJSON.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: status, body: Data())]
        expectRejectedKeepsNoOtherSignIn(collector(http, creds).collect().first)
    }
}

@Suite("Gemini adapter")
struct GeminiAdapterTests {
    private let home = URL(fileURLWithPath: "/tmp/gemini-home")
    private func collector(_ http: SpyTransport, _ creds: SpyCredentials,
                           enabled: Bool = true,
                           runner: FakeUsageRunner = FakeUsageRunner(),
                           environment: [String: String] = [:]) -> GeminiUsageCollector {
        GeminiUsageCollector(enabled: enabled, http: http, credentials: creds,
                             runner: runner, home: home, environment: environment,
                             now: { Date(timeIntervalSince1970: 1_700_000_000) })
    }

    @Test("disabled does zero reads and zero requests")
    func disabled() {
        let http = SpyTransport(); let creds = SpyCredentials()
        let runner = FakeUsageRunner()
        #expect(collector(http, creds, enabled: false, runner: runner).collect().isEmpty)
        #expect(creds.reads == 0 && http.requests.isEmpty && runner.requests.isEmpty)
    }

    @Test("reads the Gemini CLI 0.58 Keychain JSON shape before the legacy file")
    func keychainCredential() {
        let http = SpyTransport(); let creds = SpyCredentials(); let runner = FakeUsageRunner()
        let keychain = #"{"serverName":"main-account","token":{"accessToken":"keychain-access","refreshToken":"unused-refresh","tokenType":"Bearer","scope":"scope","expiresAt":9999999999999},"updatedAt":1700000000000}"#
        runner.respond = { _ in UsageProcessResult(lines: [keychain], outcome: .exited(0)) }
        http.queue = [
            UsageHTTPResponse(status: 200, body: #"{"cloudaicompanionProject":"project-1"}"#.data(using: .utf8)!),
            UsageHTTPResponse(status: 200, body: #"{"buckets":[{"modelId":"gemini-pro","remainingFraction":0.5,"resetTime":"2023-11-20T00:00:00Z"}]}"#.data(using: .utf8)!),
        ]
        let row = collector(http, creds, runner: runner).collect().first
        #expect(row?.state == .ok)
        #expect(creds.reads == 0)
        #expect(runner.requests.first?.arguments == [
            "find-generic-password", "-a", "main-account", "-s", "gemini-cli-oauth", "-w",
        ])
        #expect(http.requests.first?.headers["Authorization"] == "Bearer keychain-access")
    }

    @Test("expired Keychain credential is authoritative over the legacy file")
    func expiredKeychain() {
        let http = SpyTransport(); let creds = SpyCredentials(); let runner = FakeUsageRunner()
        let keychain = #"{"serverName":"main-account","token":{"accessToken":"expired","expiresAt":1}}"#
        runner.respond = { _ in UsageProcessResult(lines: [keychain], outcome: .exited(0)) }
        creds.files["/tmp/gemini-home/.gemini/oauth_creds.json"] =
            #"{"access_token":"file-token","expiry_date":9999999999999}"#.data(using: .utf8)
        #expect(collector(http, creds, runner: runner).collect().first?.state == .unavailable(.signInExpired))
        #expect(creds.reads == 0 && http.requests.isEmpty)
    }

    /// The access token lives about an hour; the refresh token behind it is what stays the same.
    @Test("a renewed access token is the same sign-in, and a renewal that failed still says whose it was")
    func aRenewedAccessTokenIsTheSameSignIn() throws {
        struct Client: GeminiOAuthClientFinding {
            func client(for cli: URL?) -> (id: String, secret: String)? { (id: "c", secret: "s") }
        }
        func read(_ access: String, refresh: String?, expired: Bool = false, renews: Bool = false,
                  inFile: Bool = false) throws -> AccountUsage {
            let runner = FakeUsageRunner(), files = SpyCredentials(), expiry = expired ? 1 : 9999999999999
            let second = refresh.map { #""refreshToken":"\#($0)","# } ?? ""
            let keychain = #"{"serverName":"main-account","token":{"accessToken":"\#(access)",\#(second)"expiresAt":\#(expiry)}}"#
            runner.respond = { _ in inFile ? UsageProcessResult(lines: [], outcome: .exited(44))
                : UsageProcessResult(lines: [keychain], outcome: .exited(0)) }
            let old = refresh.map { #""refresh_token":"\#($0)","# } ?? ""
            files.files["/tmp/gemini-home/.gemini/oauth_creds.json"] =
                Data(#"{"access_token":"\#(access)",\#(old)"expiry_date":\#(expiry)}"#.utf8)
            // No answer is queued: every request fails as an outage does.
            return try #require(GeminiUsageCollector(
                enabled: true, http: SpyTransport(), credentials: files, runner: runner, home: home,
                refreshAllowed: renews, clientFinder: Client(),
                now: { Date(timeIntervalSince1970: 1_700_000_000) }).collect().first)
        }
        let first = try read("a1", refresh: "r")
        #expect(first.state == .failed(.network) && first.signInMark?.count == 64)
        #expect(try read("a2", refresh: "r").signInMark == first.signInMark)
        let expired = try read("a1", refresh: "r", expired: true), renewing = try read("a1", refresh: "r", expired: true, renews: true)
        #expect(expired.state == .unavailable(.signInExpired) && expired.signInMark == first.signInMark)
        #expect(renewing.state == .failed(.network) && renewing.signInMark == first.signInMark)
        #expect(try read("a1", refresh: "other").signInMark != first.signInMark)
        // The older sign-in file holds the same two tokens.
        for (access, expired) in [("a1", false), ("a2", false), ("a1", true)] {
            #expect(try read(access, refresh: "r", expired: expired, inFile: true).signInMark == first.signInMark)
        }
        // Without a refresh token the access token is all there is.
        let alone = try read("a1", refresh: nil)
        #expect(alone.signInMark?.count == 64 && alone.signInMark != first.signInMark)
        #expect(try read("a1", refresh: nil, expired: true).signInMark == alone.signInMark)
        #expect(try read("a2", refresh: nil).signInMark != alone.signInMark)
    }

    @Test("encrypted file storage is unsupported and treated as no sign-in")
    func encryptedStorage() {
        let http = SpyTransport(); let creds = SpyCredentials(); let runner = FakeUsageRunner()
        creds.files["/tmp/gemini-home/.gemini/oauth_creds.json"] =
            #"{"access_token":"file-token","expiry_date":9999999999999}"#.data(using: .utf8)
        #expect(collector(http, creds, runner: runner,
                          environment: ["GEMINI_FORCE_ENCRYPTED_FILE_STORAGE": "true"])
            .collect().first?.state == .unavailable(.noSignIn))
        #expect(creds.reads == 0 && runner.requests.isEmpty && http.requests.isEmpty)
    }

    @Test("two-step flow: project id then buckets, direction inverted once, nil duration")
    func happy() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/gemini-home/.gemini/oauth_creds.json"] = #"{"access_token":"t1","expiry_date":9999999999999}"#.data(using: .utf8)
        http.queue = [
            UsageHTTPResponse(status: 200, body: #"{"cloudaicompanionProject":"p-123"}"#.data(using: .utf8)!),
            UsageHTTPResponse(status: 200, body: #"{"buckets":[{"modelId":"gemini-pro","remainingFraction":0.2,"resetTime":"2023-11-20T00:00:00Z"},{"modelId":"gemini-flash","remainingFraction":0.9,"resetTime":"2023-11-20T00:00:00Z"}]}"#.data(using: .utf8)!),
        ]
        let rows = collector(http, creds).collect()
        #expect(rows.count == 1 && rows[0].state == .ok)
        #expect(rows[0].windows.count == 2)
        #expect(abs((rows[0].windows[0].usedPercent) - 80) < 0.001)  // 1-0.2
        #expect(abs((rows[0].windows[1].usedPercent) - 10) < 0.001)  // 1-0.9
        #expect(rows[0].windows[0].durationMinutes == nil)
        #expect(rows[0].windows[0].scope == "gemini-pro")
        #expect(http.requests.count == 2)
        #expect(http.requests[0].url.absoluteString.contains("loadCodeAssist"))
        #expect(http.requests[1].url.absoluteString.contains("retrieveUserQuota"))
        #expect(String(data: http.requests[1].body ?? Data(), encoding: .utf8) == #"{"project":"p-123"}"#)
    }

    @Test("malformed bucket fails the collection, never silently drops")
    func malformed() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/gemini-home/.gemini/oauth_creds.json"] = #"{"access_token":"t1","expiry_date":9999999999999}"#.data(using: .utf8)
        http.queue = [
            UsageHTTPResponse(status: 200, body: #"{"cloudaicompanionProject":"p"}"#.data(using: .utf8)!),
            UsageHTTPResponse(status: 200, body: #"{"buckets":[{"modelId":"ok","remainingFraction":0.5},{"modelId":"bad"}]}"#.data(using: .utf8)!),
        ]
        #expect(collector(http, creds).collect().first?.state == .unavailable(.schemaChanged))
    }

    @Test("expired token is sign-in")
    func expired() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/gemini-home/.gemini/oauth_creds.json"] = #"{"access_token":"t1","expiry_date":1}"#.data(using: .utf8)
        #expect(collector(http, creds).collect().first?.state == .unavailable(.signInExpired))
        #expect(http.requests.isEmpty)
    }

    @Test("malformed flat OAuth credential file is schema changed")
    func malformedLegacyCredentials() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/gemini-home/.gemini/oauth_creds.json"] =
            #"{"access_token":7,"expiry_date":"bad"}"#.data(using: .utf8)
        #expect(collector(http, creds).collect().first?.state == .unavailable(.schemaChanged))
        #expect(http.requests.isEmpty)
    }

    @Test("missing local credential is noSignIn")
    func missingCredential() {
        let http = SpyTransport(); let creds = SpyCredentials()
        #expect(collector(http, creds).collect().first?.state == .unavailable(.noSignIn))
        #expect(http.requests.isEmpty)
    }

    @Test("server 401 and 403 at project lookup are sign-in rejections", arguments: [401, 403])
    func projectLookupRejected(status: Int) {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/gemini-home/.gemini/oauth_creds.json"] =
            #"{"access_token":"t1","expiry_date":9999999999999}"#.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: status, body: Data())]
        expectRejectedKeepsNoOtherSignIn(collector(http, creds).collect().first)
        #expect(http.requests.count == 1)
    }

    @Test("server 401 and 403 at quota lookup are sign-in rejections", arguments: [401, 403])
    func quotaLookupRejected(status: Int) {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/gemini-home/.gemini/oauth_creds.json"] =
            #"{"access_token":"t1","expiry_date":9999999999999}"#.data(using: .utf8)
        http.queue = [
            UsageHTTPResponse(status: 200, body: #"{"cloudaicompanionProject":"p"}"#.data(using: .utf8)!),
            UsageHTTPResponse(status: status, body: Data()),
        ]
        expectRejectedKeepsNoOtherSignIn(collector(http, creds).collect().first)
        #expect(http.requests.count == 2)
    }

    @Test("403 with the unsupported-service phrase is a sign-in rejection without retaining its body")
    func unsupported403() throws {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/gemini-home/.gemini/oauth_creds.json"] =
            #"{"access_token":"t1","expiry_date":9999999999999}"#.data(using: .utf8)
        http.queue = [
            UsageHTTPResponse(status: 200, body: #"{"cloudaicompanionProject":"p"}"#.data(using: .utf8)!),
            UsageHTTPResponse(status: 403, body: Data("API is no longer supported".utf8)),
        ]
        let row = try #require(collector(http, creds).collect().first)
        #expect(row.state == .failed(.signInRejected))
        let snapshot = UsageSnapshot(usages: [row], generatedAt: Date(), showEmails: true)
        #expect(!String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self)
            .contains("no longer supported"))
    }
}

@Suite("Devin adapter")
struct DevinAdapterTests {
    private let home = URL(fileURLWithPath: "/tmp/devin-home")
    private func collector(_ http: SpyTransport, _ creds: SpyCredentials,
                           runner: FakeRunner = FakeRunner(),
                           enabled: Bool = true) -> DevinUsageCollector {
        DevinUsageCollector(enabled: enabled, http: http, credentials: creds,
                            runner: runner, cli: URL(fileURLWithPath: "/usr/bin/devin"),
                            clientVersion: "1.0", home: home,
                            now: { Date(timeIntervalSince1970: 1_700_000_000) })
    }
    struct FakeRunner: UsageProcessRunner {
        var response = UsageProcessResult(lines: ["devin 2.3.4"], outcome: .exited(0))
        func run(_ request: UsageProcessRequest) -> UsageProcessResult { response }
    }
    private var toml: String { #"api_key = "d1""# }

    @Test("disabled does zero reads/requests/processes")
    func disabled() {
        let http = SpyTransport(); let creds = SpyCredentials()
        #expect(collector(http, creds, enabled: false).collect().isEmpty)
        #expect(creds.reads == 0 && http.requests.isEmpty)
    }

    @Test("happy path: quota plan + remaining->used, daily+weekly windows, fixed host")
    func happy() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/devin-home/.local/share/devin/credentials.toml"] = toml.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: 200, body: #"{"userStatus":{"planStatus":{"dailyQuotaRemainingPercent":25,"dailyQuotaResetAtUnix":1700500000,"weeklyQuotaRemainingPercent":80,"weeklyQuotaResetAtUnix":1700900000,"planInfo":{"planName":"Solo","billingStrategy":"BILLING_STRATEGY_QUOTA"}}}}"#.data(using: .utf8)!)]
        let rows = collector(http, creds).collect()
        #expect(rows.count == 1 && rows[0].state == .ok && rows[0].plan == "Solo")
        #expect(rows[0].windows.count == 2)
        #expect(rows[0].windows[0].usedPercent == 75)   // 100-25 daily
        #expect(rows[0].windows[1].usedPercent == 20)   // 100-80 weekly
        #expect(http.requests.first?.url.host == "server.codeium.com")
        #expect(http.requests.first?.headers["Connect-Protocol-Version"] == "1")
        let body = String(data: http.requests.first?.body ?? Data(), encoding: .utf8) ?? ""
        #expect(body.contains("\"apiKey\":\"d1\""))
        #expect(body.contains("\"extensionName\":\"devin-cli\""))
        #expect(body.contains("\"extensionVersion\":\"2.3.4\""))
    }

    @Test("hidden windows are absent, not reported")
    func hidden() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/devin-home/.local/share/devin/credentials.toml"] = toml.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: 200, body: #"{"userStatus":{"planStatus":{"hideDailyQuota":true,"weeklyQuotaRemainingPercent":80,"weeklyQuotaResetAtUnix":1700900000,"planInfo":{"billingStrategy":"BILLING_STRATEGY_QUOTA"}}}}"#.data(using: .utf8)!)]
        let rows = collector(http, creds).collect()
        #expect(rows[0].windows.count == 1 && rows[0].windows[0].scope == nil)
        #expect(rows[0].windows[0].durationMinutes == 10080)
    }

    @Test("proto3 omitted zero only on quota plan + valid reset")
    func omittedZero() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/devin-home/.local/share/devin/credentials.toml"] = toml.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: 200, body: #"{"userStatus":{"planStatus":{"weeklyQuotaResetAtUnix":1700900000,"planInfo":{"billingStrategy":"BILLING_STRATEGY_QUOTA"}}}}"#.data(using: .utf8)!)]
        let rows = collector(http, creds).collect()
        #expect(rows[0].windows.count == 1 && rows[0].windows[0].usedPercent == 100)
    }

    @Test("arbitrary configured server fails closed, no request")
    func rogueServer() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/devin-home/.local/share/devin/credentials.toml"] = #"api_server_url = "https://evil.example""#.data(using: .utf8)
        let rows = collector(http, creds).collect()
        #expect(rows.first?.state == .unavailable(.noSignIn))
        #expect(http.requests.isEmpty)
    }

    @Test("missing local credential is noSignIn")
    func missingCredential() {
        let http = SpyTransport(); let creds = SpyCredentials()
        #expect(collector(http, creds).collect().first?.state == .unavailable(.noSignIn))
        #expect(http.requests.isEmpty)
    }

    @Test("server 401 and 403 reject a present credential", arguments: [401, 403])
    func rejectedCredential(status: Int) {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/devin-home/.local/share/devin/credentials.toml"] = toml.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: status, body: Data())]
        expectRejectedKeepsNoOtherSignIn(collector(http, creds).collect().first)
        #expect(http.requests.count == 1)
    }
}

@Suite("OpenCode adapter")
struct OpenCodeAdapterTests {
    private let home = URL(fileURLWithPath: "/tmp/oc-home")
    private func collector(_ http: SpyTransport, _ creds: SpyCredentials,
                           enabled: Bool = true) -> OpenCodeUsageCollector {
        OpenCodeUsageCollector(enabled: enabled, http: http, credentials: creds,
                               home: home, now: { Date(timeIntervalSince1970: 1_700_000_000) })
    }

    @Test("disabled does zero reads and zero requests")
    func disabled() {
        let http = SpyTransport(); let creds = SpyCredentials()
        #expect(collector(http, creds, enabled: false).collect().isEmpty)
        #expect(creds.reads == 0 && http.requests.isEmpty)
    }

    @Test("happy path preserves all three windows")
    func happy() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/oc-home/.local/share/opencode/auth.json"] = #"{"opencode-go":{"type":"api","key":"g1"}}"#.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: 200, body: #"{"usage":{"rolling":{"percent":30,"resetsAt":"2023-11-15T00:00:00Z"},"weekly":{"percent":55,"resetsAt":"2023-11-20T00:00:00Z"},"monthly":{"percent":10,"resetsAt":null}}}"#.data(using: .utf8)!)]
        let rows = collector(http, creds).collect()
        #expect(rows.count == 1 && rows[0].state == .ok && rows[0].windows.count == 3)
        #expect(rows[0].windows[0].usedPercent == 30)
        #expect(http.requests.first?.url.absoluteString == "https://opencode.ai/zen/go/v1/usage")
        #expect(http.requests.first?.headers["Authorization"] == "Bearer g1")
    }

    @Test("server 401 rejects a present credential")
    func rejectedCredential() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/oc-home/.local/share/opencode/auth.json"] = #"{"opencode-go":{"type":"api","key":"g1"}}"#.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: 401, body: Data())]
        expectRejectedKeepsNoOtherSignIn(collector(http, creds).collect().first)
    }

    @Test("403 means no Go plan, not rejected sign-in")
    func noGoPlan() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/oc-home/.local/share/opencode/auth.json"] = #"{"opencode-go":{"type":"api","key":"g1"}}"#.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: 403, body: Data())]
        let row = collector(http, creds).collect().first
        #expect(row?.state == .notReporting)
        #expect(row?.windows.isEmpty == true)
    }

    @Test("missing local credential is noSignIn")
    func missingCredential() {
        let http = SpyTransport(); let creds = SpyCredentials()
        #expect(collector(http, creds).collect().first?.state == .unavailable(.noSignIn))
        #expect(http.requests.isEmpty)
    }

    @Test("other-provider key is ignored")
    func foreignKey() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/oc-home/.local/share/opencode/auth.json"] = #"{"anthropic":{"type":"api","key":"x"}}"#.data(using: .utf8)
        #expect(collector(http, creds).collect().first?.state == .unavailable(.noSignIn))
        #expect(http.requests.isEmpty)
    }

    // MARK: - OpenCode 2 SQLite (opencode.db)

    private struct DBLogin {
        let integration: String
        let value: String
        let active: Bool
        let createdAt: Int64

        static func key(_ key: String, for integration: String = "opencode-go",
                        active: Bool = true, createdAt: Int64 = 1) -> DBLogin {
            DBLogin(integration: integration, value: #"{"type":"key","key":"\#(key)"}"#,
                    active: active, createdAt: createdAt)
        }

        static func oauth(_ token: String, workspace: String? = "wrk_1",
                          expires: Int64 = 0, server: String = "https://opencode.ai/console",
                          active: Bool = true, createdAt: Int64 = 1) -> DBLogin {
            let orgPart = workspace.map { #","orgID":"\#($0)""# } ?? ""
            return DBLogin(
                integration: "opencode",
                value: #"{"type":"oauth","methodID":"device","refresh":"r1","access":"\#(token)","expires":\#(expires),"metadata":{"server":"\#(server)"\#(orgPart)}}"#,
                active: active, createdAt: createdAt
            )
        }
    }

    private static let okUsageBody = #"{"usage":{"rolling":{"percent":30,"resetsAt":"2023-11-15T00:00:00Z"},"weekly":{"percent":55,"resetsAt":"2023-11-20T00:00:00Z"},"monthly":{"percent":10,"resetsAt":null}}}"#.data(using: .utf8)!

    private func makeOpenCodeTempHome(logins: [DBLogin]?, dataDirOverride: Bool = false) throws -> (root: URL, env: [String: String]) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oc-v2-\(UUID().uuidString)")
        let dataDir = dataDirOverride ? root : root.appendingPathComponent(".local/share/opencode")
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let dbURL = dataDir.appendingPathComponent("opencode.db")
        var handle: OpaquePointer?
        #expect(sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
        defer { sqlite3_close(handle) }
        if let logins {
            let createSQL = """
            CREATE TABLE credential (
                id TEXT PRIMARY KEY,
                integration_id TEXT,
                label TEXT NOT NULL,
                value TEXT NOT NULL,
                connector_id TEXT,
                method_id TEXT,
                active INTEGER,
                time_created INTEGER NOT NULL,
                time_updated INTEGER NOT NULL
            );
            """
            #expect(sqlite3_exec(handle, createSQL, nil, nil, nil) == SQLITE_OK)
            for (index, login) in logins.enumerated() {
                var stmt: OpaquePointer?
                let insertSQL = "INSERT INTO credential VALUES (?, ?, 'default', ?, NULL, NULL, ?, ?, ?)"
                #expect(sqlite3_prepare_v2(handle, insertSQL, -1, &stmt, nil) == SQLITE_OK)
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                sqlite3_bind_text(stmt, 1, "cred_\(index)", -1, transient)
                sqlite3_bind_text(stmt, 2, login.integration, -1, transient)
                sqlite3_bind_text(stmt, 3, login.value, -1, transient)
                sqlite3_bind_int64(stmt, 4, login.active ? 1 : 0)
                sqlite3_bind_int64(stmt, 5, login.createdAt)
                sqlite3_bind_int64(stmt, 6, login.createdAt)
                #expect(sqlite3_step(stmt) == SQLITE_DONE)
                sqlite3_finalize(stmt)
            }
        } else {
            // OpenCode 1 database without a credential table.
            #expect(sqlite3_exec(handle, "CREATE TABLE message (id TEXT PRIMARY KEY, data TEXT);", nil, nil, nil) == SQLITE_OK)
        }
        return (root, dataDirOverride ? ["OPENCODE_DATA_DIR": root.path] : [:])
    }

    @Test("OpenCode 2 OAuth sign-in in opencode.db takes priority over stored keys and auth.json, sending x-opencode-org-id")
    func openCode2OAuthPriorityAndWorkspace() throws {
        let (root, env) = try makeOpenCodeTempHome(logins: [
            .key("db-go-key", for: "opencode-go", createdAt: 10),
            .oauth("oauth-access", workspace: "wrk_team1", expires: 2_000_000_000_000, createdAt: 1),
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files[root.appendingPathComponent(".local/share/opencode/auth.json").path] =
            #"{"opencode-go":{"type":"api","key":"legacy-file-key"}}"#.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: 200, body: Self.okUsageBody)]

        let rows = OpenCodeUsageCollector(enabled: true, http: http, credentials: creds,
                                          home: root, environment: env,
                                          now: { Date(timeIntervalSince1970: 1_700_000_000) }).collect()
        #expect(rows.count == 1 && rows[0].state == .ok && rows[0].windows.count == 3)
        #expect(http.requests.first?.headers["Authorization"] == "Bearer oauth-access")
        #expect(http.requests.first?.headers["x-opencode-org-id"] == "wrk_team1")
    }

    @Test("OpenCode 2: one token in another workspace is another sign-in, and an expired one is still its own")
    func openCode2WorkspaceIsPartOfTheSignIn() throws {
        func read(_ workspace: String, at seconds: TimeInterval = 1_700_000_000) throws -> AccountUsage {
            let (root, env) = try makeOpenCodeTempHome(logins: [
                .oauth("oauth-access", workspace: workspace, expires: 1_700_003_600_000)])
            defer { try? FileManager.default.removeItem(at: root) }
            let http = SpyTransport()
            http.queue = [UsageHTTPResponse(status: 503, body: Data())]
            return try #require(OpenCodeUsageCollector(enabled: true, http: http, credentials: SpyCredentials(), home: root,
                                                       environment: env, now: { Date(timeIntervalSince1970: seconds) })
                .collect().first)
        }
        let one = try read("wrk_one"), other = try read("wrk_two"), later = try read("wrk_one", at: 1_700_007_200)
        #expect(one.state == .failed(.serverError) && one.signInMark != nil && other.signInMark != nil)
        #expect(one.signInMark != other.signInMark)
        #expect(later.state == .unavailable(.signInExpired) && later.signInMark == one.signInMark)
    }

    @Test("OpenCode 2 stored keys prefer active opencode-go over inactive newer or shared opencode keys and legacy auth.json")
    func openCode2KeyPrecedence() throws {
        let (root, env) = try makeOpenCodeTempHome(logins: [
            .key("shared-key", for: "opencode", active: true, createdAt: 20),
            .key("inactive-newer-go", for: "opencode-go", active: false, createdAt: 15),
            .key("active-go-key", for: "opencode-go", active: true, createdAt: 5),
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files[root.appendingPathComponent(".local/share/opencode/auth.json").path] =
            #"{"opencode-go":{"type":"api","key":"legacy-file-key"}}"#.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: 200, body: Self.okUsageBody)]

        let rows = OpenCodeUsageCollector(enabled: true, http: http, credentials: creds,
                                          home: root, environment: env,
                                          now: { Date(timeIntervalSince1970: 1_700_000_000) }).collect()
        #expect(rows.first?.state == .ok)
        #expect(http.requests.first?.headers["Authorization"] == "Bearer active-go-key")
        #expect(http.requests.first?.headers["x-opencode-org-id"] == nil)
    }

    @Test("OpenCode 2 shared opencode key is used when no opencode-go key or OAuth sign-in exists")
    func openCode2SharedKeyFallback() throws {
        let (root, env) = try makeOpenCodeTempHome(logins: [
            .key("other-vendor", for: "openai"),
            .key("shared-opencode-key", for: "opencode"),
        ], dataDirOverride: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let http = SpyTransport(); let creds = SpyCredentials()
        http.queue = [UsageHTTPResponse(status: 200, body: Self.okUsageBody)]

        let rows = OpenCodeUsageCollector(enabled: true, http: http, credentials: creds,
                                          home: home, environment: env,
                                          now: { Date(timeIntervalSince1970: 1_700_000_000) }).collect()
        #expect(rows.first?.state == .ok)
        #expect(http.requests.first?.headers["Authorization"] == "Bearer shared-opencode-key")
    }

    @Test("OpenCode 1 database without credential table falls back cleanly to auth.json")
    func openCode1DBFallsBackToAuthJSON() throws {
        let (root, env) = try makeOpenCodeTempHome(logins: nil)
        defer { try? FileManager.default.removeItem(at: root) }
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files[root.appendingPathComponent(".local/share/opencode/auth.json").path] =
            #"{"opencode-go":{"type":"api","key":"v1-file-key"}}"#.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: 200, body: Self.okUsageBody)]

        let rows = OpenCodeUsageCollector(enabled: true, http: http, credentials: creds,
                                          home: root, environment: env,
                                          now: { Date(timeIntervalSince1970: 1_700_000_000) }).collect()
        #expect(rows.first?.state == .ok)
        #expect(http.requests.first?.headers["Authorization"] == "Bearer v1-file-key")
    }

    @Test("an opencode.db that is a link is not read, and the old file does not stand in for it")
    func openCode2LinkedDatabase() throws {
        let (root, env) = try makeOpenCodeTempHome(logins: [.oauth("db-token")])
        defer { try? FileManager.default.removeItem(at: root) }
        let database = root.appendingPathComponent(".local/share/opencode/opencode.db")
        let elsewhere = root.appendingPathComponent("moved.db")
        try FileManager.default.moveItem(at: database, to: elsewhere)
        try FileManager.default.createSymbolicLink(at: database, withDestinationURL: elsewhere)
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files[root.appendingPathComponent(".local/share/opencode/auth.json").path] =
            #"{"opencode-go":{"type":"api","key":"old-file-key"}}"#.data(using: .utf8)
        let rows = OpenCodeUsageCollector(enabled: true, http: http, credentials: creds, home: root, environment: env).collect()
        #expect(rows.map(\.state) == [.failed(.credentialUnreadable)])
        #expect(http.requests.isEmpty)
    }

    @Test("expired OpenCode 2 OAuth sign-in falls back to stored key, or reports signInExpired with zero requests when alone")
    func openCode2ExpiredOAuth() throws {
        // Alone: reports signInExpired without touching the network.
        let (aloneRoot, aloneEnv) = try makeOpenCodeTempHome(logins: [
            .oauth("expired-token", workspace: "wrk_1", expires: 1_699_999_000_000),
        ])
        defer { try? FileManager.default.removeItem(at: aloneRoot) }
        let aloneHTTP = SpyTransport(); let aloneCreds = SpyCredentials()
        let aloneRows = OpenCodeUsageCollector(enabled: true, http: aloneHTTP, credentials: aloneCreds,
                                               home: aloneRoot, environment: aloneEnv,
                                               now: { Date(timeIntervalSince1970: 1_700_000_000) }).collect()
        #expect(aloneRows.first?.state == .unavailable(.signInExpired))
        #expect(aloneHTTP.requests.isEmpty)

        // With a key still in OpenCode 1's file: that key is used.
        aloneCreds.files[aloneRoot.appendingPathComponent(".local/share/opencode/auth.json").path] =
            #"{"opencode-go":{"type":"api","key":"old-file-key"}}"#.data(using: .utf8)
        _ = OpenCodeUsageCollector(enabled: true, http: aloneHTTP, credentials: aloneCreds, home: aloneRoot,
                                   environment: aloneEnv, now: { Date(timeIntervalSince1970: 1_700_000_000) }).collect()
        #expect(aloneHTTP.requests.map { $0.headers["Authorization"] } == ["Bearer old-file-key"])

        // Paired with a stored key: skips expired OAuth and uses the stored key.
        let (pairedRoot, pairedEnv) = try makeOpenCodeTempHome(logins: [
            .oauth("expired-token", workspace: "wrk_1", expires: 1_699_999_000_000),
            .key("fallback-db-key", for: "opencode-go"),
        ])
        defer { try? FileManager.default.removeItem(at: pairedRoot) }
        let pairedHTTP = SpyTransport(); let pairedCreds = SpyCredentials()
        pairedHTTP.queue = [UsageHTTPResponse(status: 200, body: Self.okUsageBody)]
        let pairedRows = OpenCodeUsageCollector(enabled: true, http: pairedHTTP, credentials: pairedCreds,
                                                home: pairedRoot, environment: pairedEnv,
                                                now: { Date(timeIntervalSince1970: 1_700_000_000) }).collect()
        #expect(pairedRows.first?.state == .ok)
        #expect(pairedHTTP.requests.first?.headers["Authorization"] == "Bearer fallback-db-key")
    }

    @Test("OpenCode 2 sign-in for another Console server or invalid workspace ID is never sent to opencode.ai")
    func openCode2RejectsForeignConsoleAndInvalidWorkspace() throws {
        let (root, env) = try makeOpenCodeTempHome(logins: [
            .oauth("foreign-token", workspace: "wrk_1", server: "https://console.acme.test"),
            .oauth("bad-org-token", workspace: "bad org\r\nheader", server: "https://opencode.ai/console"),
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let http = SpyTransport(); let creds = SpyCredentials()

        let rows = OpenCodeUsageCollector(enabled: true, http: http, credentials: creds,
                                          home: root, environment: env,
                                          now: { Date(timeIntervalSince1970: 1_700_000_000) }).collect()
        #expect(rows.first?.state == .unavailable(.noSignIn))
        #expect(http.requests.isEmpty)
    }

    @Test("OpenCode rate-limited window reports 100% used")
    func openCodeRateLimitedWindow() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/oc-home/.local/share/opencode/auth.json"] = #"{"opencode-go":{"type":"api","key":"g1"}}"#.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: 200, body: #"{"usage":{"rolling":{"percent":95,"status":"rate-limited","resetsAt":"2023-11-15T00:00:00Z"}}}"#.data(using: .utf8)!)]
        let row = collector(http, creds).collect().first
        #expect(row?.state == .ok)
        #expect(row?.windows.first?.usedPercent == 100)
    }
}

/// Offline protocol stub for transport tests — no real network.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data)) = { _ in (200, Data()) }
    /// Optional headers so tests can exercise the Content-Length fast path.
    nonisolated(unsafe) static var headers: [String: String] = [:]
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (status, body) = Self.handler(request)
        var fields = Self.headers
        if fields["Content-Length"] == nil && fields["Transfer-Encoding"] == nil {
            fields["Content-Length"] = String(body.count)
        }
        let resp = HTTPURLResponse(url: request.url!, statusCode: status,
                                   httpVersion: nil, headerFields: fields)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        // deliver in chunks to exercise the streaming bound
        let half = body.count / 2
        client?.urlProtocol(self, didLoad: body.prefix(half))
        client?.urlProtocol(self, didLoad: body.suffix(body.count - half))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private func stubbed() -> SystemUsageHTTPTransport {
    let c = URLSessionConfiguration.ephemeral
    c.protocolClasses = [StubProtocol.self]
    return SystemUsageHTTPTransport(configuration: c)
}

@Suite("Transport streaming bounds", .serialized)
struct TransportStreamTests {
    @Test("a real 200 JSON response passes through the delegate path")
    func success() {
        let body = #"{"ok":true,"v":42}"#.data(using: .utf8)!
        StubProtocol.handler = { _ in (200, body) }
        let req = UsageHTTPRequest(url: URL(string: "https://api2.cursor.sh/x")!,
                                 method: .get, timeout: 5)
        let r = stubbed().send(req)
        #expect(r?.status == 200)
        #expect(r?.body == body)
    }

    @Test("Content-Length above cap is rejected before any bytes arrive")
    func tooBig() {
        // declared oversized length is refused at the response stage, not after body
        StubProtocol.headers = ["Content-Length": "2000000"]
        StubProtocol.handler = { _ in (200, Data(repeating: 1, count: 16)) }
        let req = UsageHTTPRequest(url: URL(string: "https://api2.cursor.sh/x")!,
                                 method: .get, timeout: 5)
        #expect(stubbed().send(req) == nil)
        StubProtocol.headers = [:]
    }

    @Test("chunks crossing the cap mid-stream cancel")
    func crossing() {
        // two ~600KiB chunks land past the 1MiB bound together
        StubProtocol.headers = ["Transfer-Encoding": "chunked"]
        defer { StubProtocol.headers = [:] }
        StubProtocol.handler = { _ in (200, Data(repeating: 1, count: 1_200_000)) }
        let req = UsageHTTPRequest(url: URL(string: "https://api2.cursor.sh/x")!,
                                 method: .get, timeout: 5)
        #expect(stubbed().send(req) == nil)
    }
}

@Suite("Adapter error normalization")
struct AdapterStatusTests {
    private let home = URL(fileURLWithPath: "/tmp/x")
    @Test("429 and 500 normalize to failed, never a fake reading", arguments: [429, 500])
    func statuses(_ status: Int) {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/x/.grok/auth.json"] = #"{"https://auth.x.ai":{"key":"k"}}"#.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: status, body: Data())]
        let rows = GrokUsageCollector(enabled: true, http: http, credentials: creds,
                                      home: home).collect()
        #expect(rows.first?.state != .ok && rows.first?.windows.isEmpty == true)
    }
}

private final class RedirectTargetFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var hit = false
    var value: Bool { lock.lock(); defer { lock.unlock() }; return hit }
    func set(_ value: Bool) { lock.lock(); defer { lock.unlock() }; hit = value }
}

final class RedirectProtocol: URLProtocol, @unchecked Sendable {
    fileprivate static let targetHit = RedirectTargetFlag()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if request.url?.host == "evil.example" {
            Self.targetHit.set(true)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        // The 302 is the final answer: after the delegate refuses the redirect the
        // original request completes at once — no timeout involved (audit B-13). Like URLSession,
        // the refused redirect's own response is what the request returns (audit T-3).
        let r = HTTPURLResponse(url: request.url!, statusCode: 302, httpVersion: nil,
                                headerFields: ["Location": "https://evil.example"])!
        client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: "https://evil.example")!),
                            redirectResponse: r)
        client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// Answers 200, then sends one byte every 0.1 s for six seconds: never idle long enough for
/// URLSession's own timeout, so only the transport's overall wait can end it (audit T-4).
final class TrickleProtocol: URLProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: [:])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        tick(left: 60)
    }
    private func tick(left: Int) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { [self] in
            lock.lock(); let stop = stopped; lock.unlock()
            guard !stop else { return }
            guard left > 0 else { client?.urlProtocolDidFinishLoading(self); return }
            client?.urlProtocol(self, didLoad: Data([0x7B]))
            tick(left: left - 1)
        }
    }
    override func stopLoading() { lock.lock(); stopped = true; lock.unlock() }
}

/// Serves exactly `bytes` bytes, declared via Content-Length or streamed as chunks
/// without a declared length (audit B-13).
final class BodySizeProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) fileprivate static var bytes = 0
    nonisolated(unsafe) fileprivate static var chunked = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let headers: [String: String] = Self.chunked ? [:] : ["Content-Length": "\(Self.bytes)"]
        let response = HTTPURLResponse(url: request.url!, statusCode: 200,
                                       httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        var left = Self.bytes
        while left > 0 {
            let chunk = min(65_536, left)
            client?.urlProtocol(self, didLoad: Data(count: chunk))
            left -= chunk
        }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite("Provider edge regressions")
struct ProviderEdgeTests {
    private let home = URL(fileURLWithPath: "/tmp/e")

    @Test("redirect refusal: the 302 itself comes back AND the target was never invoked")
    func redirect() {
        RedirectProtocol.targetHit.set(false)
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [RedirectProtocol.self]
        let t = SystemUsageHTTPTransport(configuration: c)
        let req = UsageHTTPRequest(url: URL(string: "https://api2.cursor.sh/x")!,
                                 method: .get, timeout: 5)
        // The refused redirect completes immediately, without the old 5 s wait. Collectors take
        // anything but 200 as a failed read.
        #expect(t.send(req)?.status == 302)
        #expect(RedirectProtocol.targetHit.value == false)
    }

    @Test("a server that keeps trickling is cut off after the timeout cap plus two seconds (audit T-4)")
    func tricklingServer() {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [TrickleProtocol.self]
        let t = SystemUsageHTTPTransport(timeoutCap: 0.5, configuration: c)
        let req = UsageHTTPRequest(url: URL(string: "https://api2.cursor.sh/x")!,
                                   method: .get, timeout: 30)
        let started = Date()
        #expect(t.send(req) == nil)
        // About 2.5 s; the trickle itself would end, with a 200, after six.
        #expect(Date().timeIntervalSince(started) < 5)
    }

    @Test("the 1 MiB body cap: exactly at the limit returns, one byte over drops")
    func bodyLimit() {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [BodySizeProtocol.self]
        let t = SystemUsageHTTPTransport(configuration: c)
        let req = UsageHTTPRequest(url: URL(string: "https://api2.cursor.sh/x")!,
                                 method: .get, timeout: 30)
        for chunked in [false, true] {
            BodySizeProtocol.chunked = chunked
            for (bytes, expectNil) in [(1_048_576, false), (1_048_577, true)] {
                BodySizeProtocol.bytes = bytes
                let response = t.send(req)
                #expect((response == nil) == expectNil,
                        "chunked=\(chunked) bytes=\(bytes)")
                if !expectNil { #expect(response?.body.count == bytes) }
            }
        }
    }

    @Test("grok lookalike auth origin supplies no token")
    func grokLookalike() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/e/.grok/auth.json"] = #"{"https://auth.x.ai.evil":{"key":"k"}}"#.data(using: .utf8)
        let rows = GrokUsageCollector(enabled: true, http: http, credentials: creds, home: home).collect()
        #expect(rows.first?.state == .unavailable(.noSignIn) && http.requests.isEmpty)
    }

    @Test("grok multiple trusted entries with no selection fail closed")
    func grokAmbiguous() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/e/.grok/auth.json"] = #"{"https://auth.x.ai":{"key":"k1"},"https://auth.x.ai::other":{"key":"k2"}}"#.data(using: .utf8)
        let rows = GrokUsageCollector(enabled: true, http: http, credentials: creds, home: home).collect()
        #expect(rows.first?.state == .unavailable(.noSignIn) && http.requests.isEmpty)
    }

    @Test("gemini same model with two tokenTypes stays distinct; contradiction fails")
    func geminiTokenTypes() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/e/.gemini/oauth_creds.json"] = #"{"access_token":"t","expiry_date":9999999999999}"#.data(using: .utf8)
        http.queue = [
            UsageHTTPResponse(status: 200, body: #"{"cloudaicompanionProject":"p"}"#.data(using: .utf8)!),
            UsageHTTPResponse(status: 200, body: #"{"buckets":[{"modelId":"g","tokenType":"input","remainingFraction":0.5,"resetTime":"2025-01-01T00:00:00Z"},{"modelId":"g","tokenType":"output","remainingFraction":0.7,"resetTime":"2025-01-01T00:00:00Z"}]}"#.data(using: .utf8)!),
        ]
        let rows = GeminiUsageCollector(enabled: true, http: http, credentials: creds,
                                        runner: FakeUsageRunner(), home: home).collect()
        #expect(rows.first?.windows.count == 2)
        #expect(rows.first?.windows.first?.scope == "g [input]")
        // contradictory duplicate for the same scope fails the whole read
        http.queue = [
            UsageHTTPResponse(status: 200, body: #"{"cloudaicompanionProject":"p"}"#.data(using: .utf8)!),
            UsageHTTPResponse(status: 200, body: #"{"buckets":[{"modelId":"g","tokenType":"input","remainingFraction":0.5,"resetTime":"2025-01-01T00:00:00Z"},{"modelId":"g","tokenType":"input","remainingFraction":0.9,"resetTime":"2025-01-01T00:00:00Z"}]}"#.data(using: .utf8)!),
        ]
        #expect(GeminiUsageCollector(enabled: true, http: http, credentials: creds,
                                     runner: FakeUsageRunner(), home: home)
            .collect().first?.state == .unavailable(.schemaChanged))
    }

    @Test("devin malformed preferred file never falls to weaker candidate; zero probe")
    func devinAuthoritative() {
        struct Runner: UsageProcessRunner {
            func run(_ r: UsageProcessRequest) -> UsageProcessResult {
                UsageProcessResult(lines: ["devin 2.3.4"], outcome: .exited(0))
            }
        }
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/e/.local/share/devin/credentials.toml"] = #"api_key = "broken\"#.data(using: .utf8)
        creds.files["/tmp/e/.config/devin/credentials.toml"] = #"api_key = "weaker""#.data(using: .utf8)
        let rows = DevinUsageCollector(enabled: true, http: http, credentials: creds,
                                       runner: Runner(), cli: URL(fileURLWithPath: "/usr/bin/devin"),
                                       clientVersion: "1.0", home: home).collect()
        #expect(rows.first?.state != .ok && http.requests.isEmpty)
    }

    @Test("devin banner noise version produces no request")
    func devinBadVersion() {
        struct Runner: UsageProcessRunner {
            func run(_ r: UsageProcessRequest) -> UsageProcessResult {
                UsageProcessResult(lines: ["banner noise no version"], outcome: .exited(0))
            }
        }
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/e/.local/share/devin/credentials.toml"] = #"api_key = "k""#.data(using: .utf8)
        let rows = DevinUsageCollector(enabled: true, http: http, credentials: creds,
                                       runner: Runner(), cli: URL(fileURLWithPath: "/usr/bin/devin"),
                                       clientVersion: "1.0", home: home).collect()
        // The CLI answered, in a shape this build can't read: a changed format, not a missing CLI (B2-U-02).
        #expect(rows.first?.state == .unavailable(.schemaChanged) && http.requests.isEmpty)
    }

    @Test("devin --version failures keep their own reason (audit B2-U-02)",
          arguments: [(UsageProcessResult.Outcome.timedOut, UsageState.failed(.timeout)),
                      (.failedToStart, .failed(.cliFailedToStart)),
                      (.exited(1), .failed(.refused))])
    func devinVersionFailures(outcome: UsageProcessResult.Outcome, expected: UsageState) {
        struct Runner: UsageProcessRunner {
            let outcome: UsageProcessResult.Outcome
            func run(_ r: UsageProcessRequest) -> UsageProcessResult {
                UsageProcessResult(lines: ["devin 2.3.4"], outcome: outcome)
            }
        }
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/e/.local/share/devin/credentials.toml"] = #"api_key = "k""#.data(using: .utf8)
        // A CLI that is there (the runner is a fake, so it never runs).
        let rows = DevinUsageCollector(enabled: true, http: http, credentials: creds,
                                       runner: Runner(outcome: outcome), cli: URL(fileURLWithPath: "/usr/bin/true"),
                                       clientVersion: "1.0", home: home).collect()
        #expect(rows.first?.state == expected && http.requests.isEmpty)
    }

    @Test("opencode override data dir reads <dir>/auth.json directly")
    func opencodeOverride() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/override/auth.json"] = #"{"opencode-go":{"type":"api","key":"g"}}"#.data(using: .utf8)
        let c = OpenCodeUsageCollector(enabled: true, http: http, credentials: creds, home: home,
                                       environment: ["OPENCODE_DATA_DIR": "/tmp/override"])
        #expect(c.collect().first?.state != .unavailable(.noSignIn))
    }

    @Test("opencode successful read is subscription Go")
    func opencodeGo() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/e/.local/share/opencode/auth.json"] = #"{"opencode-go":{"type":"api","key":"g"}}"#.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: 200, body: #"{"usage":{"weekly":{"percent":40,"resetsAt":null}}}"#.data(using: .utf8)!)]
        let row = OpenCodeUsageCollector(enabled: true, http: http, credentials: creds, home: home)
            .collect().first
        #expect(row?.state == .ok && row?.plan == "Go" && row?.authentication == .subscription)
    }

    @Test("credential reader rejects Int.max limit and non-regular paths")
    func readerBounds() throws {
        // A file the reader can read, so a nil below comes from the bound and not a missing file (audit T-3).
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("creds-\(UUID().uuidString)")
        try Data("{}".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(UsageFileCredentialReader().read(file) == Data("{}".utf8))
        #expect(UsageFileCredentialReader(limit: Int.max - 1).read(file) == nil)
        #expect(UsageFileCredentialReader(limit: Int.max).read(file) == nil)
        #expect(UsageFileCredentialReader().read(URL(fileURLWithPath: "/tmp")) == nil)
        // A FIFO with no writer would block the reader in open(2) if nothing checked for a regular file.
        let fifo = FileManager.default.temporaryDirectory.appendingPathComponent("creds-fifo-\(UUID().uuidString)")
        #expect(mkfifo(fifo.path, 0o600) == 0)
        defer { unlink(fifo.path) }
        let done = DispatchSemaphore(value: 0)
        // Its own thread: under a full parallel run the global queue can be busy with other tests' waits.
        Thread {
            _ = UsageFileCredentialReader().read(fifo)
            done.signal()
        }.start()
        let returned = done.wait(timeout: .now() + 3) == .success
        if !returned {
            // Release the blocked reader so the run can go on.
            let writer = open(fifo.path, O_WRONLY | O_NONBLOCK)
            if writer >= 0 { close(writer) }
            _ = done.wait(timeout: .now() + 2)
        }
        #expect(returned)
    }
}

@Suite("Cursor bounded credentials")
struct CursorCredentialTests {
    private let home = URL(fileURLWithPath: "/tmp/cx")

    @Test("disabled does zero keychain probes and zero file reads")
    func disabled() {
        let runner = FakeUsageRunner(); let creds = SpyCredentials()
        let c = CursorUsageCollector(enabled: false, runner: runner,
                                   http: FakeUsageHTTP(), home: home, credentials: creds)
        #expect(c.collect().isEmpty)
        #expect(creds.reads == 0)
        #expect(runner.requests.isEmpty)
    }

    @Test("keychain overflow is authoritative-bad, no file fallback")
    func overflow() {
        let runner = FakeUsageRunner()
        runner.respond = { _ in UsageProcessResult(lines: [], outcome: .outputLimit) }
        let creds = SpyCredentials()
        creds.files["/tmp/cx/.cursor/auth.json"] = #"{"accessToken":"filetoken"}"#.data(using: .utf8)
        let c = CursorUsageCollector(enabled: true, runner: runner,
                                   http: FakeUsageHTTP(), home: home, credentials: creds)
        let rows = c.collect()
        #expect(rows.first?.state == .unavailable(.noSignIn))
        #expect(creds.reads == 0) // never reached the file
    }

    @Test("malformed nonempty keychain token is authoritative-bad, no fallback")
    func malformed() {
        let runner = FakeUsageRunner()
        runner.respond = { _ in UsageProcessResult(lines: ["bad\ntoken"], outcome: .exited(0)) }
        let creds = SpyCredentials()
        creds.files["/tmp/cx/.cursor/auth.json"] = #"{"accessToken":"filetoken"}"#.data(using: .utf8)
        let c = CursorUsageCollector(enabled: true, runner: runner,
                                   http: FakeUsageHTTP(), home: home, credentials: creds)
        let rows = c.collect()
        #expect(rows.first?.state == .unavailable(.noSignIn))
        #expect(creds.reads == 0)
    }

    @Test("a Keychain without the item falls back to the bounded auth file")
    func fallback() {
        let runner = FakeUsageRunner()
        runner.respond = { _ in UsageProcessResult(lines: [], outcome: .exited(44)) }
        let creds = SpyCredentials()
        creds.files["/tmp/cx/.cursor/auth.json"] = #"{"accessToken":"filetoken"}"#.data(using: .utf8)
        let c = CursorUsageCollector(enabled: true, runner: runner,
                                   http: FakeUsageHTTP(), home: home, credentials: creds)
        _ = c.collect()
        #expect(creds.reads == 1)
    }

    @Test("missing local credential is noSignIn")
    func missingCredential() {
        let runner = FakeUsageRunner()
        runner.respond = { _ in UsageProcessResult(lines: [], outcome: .exited(44)) }
        let creds = SpyCredentials()
        let http = FakeUsageHTTP()
        let c = CursorUsageCollector(enabled: true, runner: runner,
            http: http, home: home, credentials: creds)
        #expect(c.collect().first?.state == .unavailable(.noSignIn))
        #expect(http.calls.isEmpty)
    }

    @Test("server 401 and 403 reject a present credential", arguments: [401, 403])
    func rejectedCredential(status: Int) {
        let runner = FakeUsageRunner()
        runner.respond = { _ in UsageProcessResult(lines: [], outcome: .exited(44)) }
        let creds = SpyCredentials()
        creds.files["/tmp/cx/.cursor/auth.json"] = #"{"accessToken":"filetoken"}"#.data(using: .utf8)
        let http = FakeUsageHTTP()
        http.respond = { _ in (status: status, body: Data()) }
        let c = CursorUsageCollector(enabled: true, runner: runner,
            http: http, home: home, credentials: creds)
        expectRejectedKeepsNoOtherSignIn(c.collect().first)
        #expect(http.calls.count == 1)
    }
}

extension GrokAdapterTests {
    @Test("one expired plus one valid entry still uses the valid token")
    func expiredPlusValid() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/grok-home/.grok/auth.json"] = #"{"https://auth.x.ai":{"key":"old","expires_at":"2020-01-01T00:00:00Z"},"https://auth.x.ai::b":{"key":"k1","expires_at":"2999-01-01T00:00:00Z"}}"#.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: 200, body: #"{"config":{"creditUsagePercent":40,"currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY","end":"2023-11-20T00:00:00Z"},"subscriptionTier":"x"}}"#.data(using: .utf8)!)]
        let row = collector(http, creds).collect().first
        #expect(row?.state == .ok)
        #expect(http.requests.count == 1)
        #expect(http.requests.first?.headers["Authorization"] == "Bearer k1")
    }

    private final class SpyGrokRunner: UsageProcessRunner, @unchecked Sendable {
        var requests: [UsageProcessRequest] = []
        var reply: UsageProcessResult
        init(reply: UsageProcessResult = UsageProcessResult(lines: [], outcome: .exited(0))) {
            self.reply = reply
        }
        func run(_ request: UsageProcessRequest) -> UsageProcessResult {
            requests.append(request)
            return reply
        }
    }

    private static let cursorSessionAuth = #"{"cursor::session":{"key":"cursor-token","refresh_token":"cursor-refresh","auth_mode":"oidc","oidc_issuer":"https://cursor.com","expires_at":"2099-01-01T00:00:00Z","email":null}}"#
    private static let grok2WeeklyJSON = #"{"status":"ok","plan":"Premium","period":"weekly","usedPercent":26.11,"resetsAt":"2026-12-06T14:10:02Z","payAsYouGo":{"mode":"unlimited","usedCents":4200},"partialFailure":null}"#
    private static let grokCLI = URL(fileURLWithPath: "/usr/local/bin/grok")

    @Test("Grok 2.x Cursor OIDC sign-in runs `grok usage --json`, never hits xAI, and parses plan + window")
    func grok2CursorSessionHappy() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/grok-custom/auth.json"] = Self.cursorSessionAuth.data(using: .utf8)
        let runner = SpyGrokRunner(reply: UsageProcessResult(
            lines: ["Checking account...", Self.grok2WeeklyJSON, "Done"], outcome: .exited(0)
        ))
        let rows = GrokUsageCollector(
            enabled: true, http: http, credentials: creds, runner: runner, cli: Self.grokCLI,
            home: home, environment: ["GROK_HOME": "/tmp/grok-custom", "XAI_API_KEY": "should-be-stripped"],
            now: { Date(timeIntervalSince1970: 1_700_000_000) }
        ).collect()

        #expect(http.requests.isEmpty)
        #expect(runner.requests.count == 1)
        #expect(runner.requests[0].executable == Self.grokCLI)
        #expect(runner.requests[0].arguments == ["usage", "--json"])
        #expect(runner.requests[0].environment["GROK_HOME"] == "/tmp/grok-custom")
        #expect(runner.requests[0].environment["XAI_API_KEY"] == nil)
        #expect(runner.requests[0].environment["BROWSER"] == "/usr/bin/false")

        let row = rows.first
        #expect(row?.state == .ok)
        #expect(row?.plan == "Premium")
        #expect(row?.windows.count == 1)
        #expect(row?.windows.first?.durationMinutes == 10_080)
        #expect(row?.windows.first?.usedPercent == 26.11)
        #expect(row?.windows.first?.resetsAt != nil)
    }

    @Test("Grok 2.x Cursor sign-in with missing CLI reports cliMissing and never hits xAI")
    func grok2MissingCLI() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/grok-home/.grok/auth.json"] = Self.cursorSessionAuth.data(using: .utf8)
        let runner = SpyGrokRunner()
        let rows = GrokUsageCollector(
            enabled: true, http: http, credentials: creds, runner: runner, cli: nil,
            home: home, now: { Date(timeIntervalSince1970: 1_700_000_000) }
        ).collect()
        #expect(rows.first?.state == .unavailable(.cliMissing))
        #expect(http.requests.isEmpty && runner.requests.isEmpty)
    }

    @Test("Grok CLI is never spawned when no Cursor sign-in exists or issuer is a lookalike")
    func grok2NoSpawnWithoutCursorLogin() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/grok-home/.grok/auth.json"] =
            #"{"cursor::session":{"key":"k","oidc_issuer":"https://cursor.com.evil","expires_at":"2099-01-01T00:00:00Z"}}"#.data(using: .utf8)
        let runner = SpyGrokRunner(reply: UsageProcessResult(lines: [Self.grok2WeeklyJSON], outcome: .exited(0)))
        let rows = GrokUsageCollector(
            enabled: true, http: http, credentials: creds, runner: runner, cli: Self.grokCLI,
            home: home, now: { Date(timeIntervalSince1970: 1_700_000_000) }
        ).collect()
        #expect(rows.first?.state == .unavailable(.noSignIn))
        #expect(http.requests.isEmpty && runner.requests.isEmpty)
    }

    @Test("expired Cursor sign-in delegates to CLI when refresh_token exists, fails closed as signInExpired without one")
    func grok2ExpiredCursorToken() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/grok-home/.grok/auth.json"] =
            #"{"cursor::session":{"key":"k","refresh_token":"r","oidc_issuer":"https://cursor.com","expires_at":"2020-01-01T00:00:00Z"}}"#.data(using: .utf8)
        let runner = SpyGrokRunner(reply: UsageProcessResult(lines: [Self.grok2WeeklyJSON], outcome: .exited(0)))
        let refreshed = GrokUsageCollector(
            enabled: true, http: http, credentials: creds, runner: runner, cli: Self.grokCLI,
            home: home, now: { Date(timeIntervalSince1970: 1_700_000_000) }
        ).collect()
        #expect(refreshed.first?.state == .ok && runner.requests.count == 1 && http.requests.isEmpty)

        // Without a refresh_token, an expired Cursor entry does not spawn the CLI.
        creds.files["/tmp/grok-home/.grok/auth.json"] =
            #"{"cursor::session":{"key":"k","oidc_issuer":"https://cursor.com","expires_at":"2020-01-01T00:00:00Z"}}"#.data(using: .utf8)
        let noSpawnRunner = SpyGrokRunner(reply: UsageProcessResult(lines: [Self.grok2WeeklyJSON], outcome: .exited(0)))
        let expired = GrokUsageCollector(
            enabled: true, http: http, credentials: creds, runner: noSpawnRunner, cli: Self.grokCLI,
            home: home, now: { Date(timeIntervalSince1970: 1_700_000_000) }
        ).collect()
        #expect(expired.first?.state == .unavailable(.signInExpired))
        #expect(noSpawnRunner.requests.isEmpty && http.requests.isEmpty)
    }

    @Test("Grok 2.x CLI takes over over expired 1.x xAI login, while a strictly newer valid 1.x login wins over an older Cursor entry")
    func grok2MixedWithLegacyXAI() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/grok-home/.grok/auth.json"] =
            #"{"https://auth.x.ai":{"key":"old-xai","expires_at":"2020-01-01T00:00:00Z"},"cursor::session":{"key":"c","refresh_token":"r","oidc_issuer":"https://cursor.com","expires_at":"2099-01-01T00:00:00Z"}}"#.data(using: .utf8)
        let runner = SpyGrokRunner(reply: UsageProcessResult(lines: [Self.grok2WeeklyJSON], outcome: .exited(0)))
        let upgraded = GrokUsageCollector(
            enabled: true, http: http, credentials: creds, runner: runner, cli: Self.grokCLI,
            home: home, now: { Date(timeIntervalSince1970: 1_700_000_000) }
        ).collect()
        #expect(upgraded.first?.state == .ok && runner.requests.count == 1 && http.requests.isEmpty)

        // Strictly newer unexpired xAI login wins over an older Cursor entry.
        creds.files["/tmp/grok-home/.grok/auth.json"] =
            #"{"https://auth.x.ai":{"key":"newer-xai","expires_at":"2100-01-01T00:00:00Z"},"cursor::session":{"key":"c","refresh_token":"r","oidc_issuer":"https://cursor.com","expires_at":"2099-01-01T00:00:00Z"}}"#.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: 200, body: #"{"config":{"creditUsagePercent":12,"currentPeriod":{"type":"USAGE_PERIOD_TYPE_MONTHLY","end":"2023-12-01T00:00:00Z"}}}"#.data(using: .utf8)!)]
        let runner2 = SpyGrokRunner()
        let rolledBack = GrokUsageCollector(
            enabled: true, http: http, credentials: creds, runner: runner2, cli: Self.grokCLI,
            home: home, now: { Date(timeIntervalSince1970: 1_700_000_000) }
        ).collect()
        #expect(rolledBack.first?.state == .ok && rolledBack.first?.windows.first?.usedPercent == 12)
        #expect(http.requests.count == 1 && runner2.requests.isEmpty)
    }

    @Test("Grok 2.x CLI parser handles daily/monthly periods and fails closed on missing/invalid fields")
    func grok2ParserContract() {
        if case .reading(let plan, let window) = GrokUsageCLI.parse([
            #"{"status":"ok","plan":"Pro","period":"monthly","usedPercent":0,"resetsAt":null}"#
        ]) {
            #expect(plan == "Pro" && window.durationMinutes == 43_200 && window.usedPercent == 0 && window.resetsAt == nil)
        } else {
            Issue.record("expected monthly reading")
        }
        if case .reading(_, let daily) = GrokUsageCLI.parse([
            #"{"status":"ok","period":"daily","usedPercent":100}"#
        ]) {
            #expect(daily.durationMinutes == 1_440 && daily.usedPercent == 100)
        } else {
            Issue.record("expected daily reading")
        }

        // Absent usedPercent is notReporting (never 0% used); partialFailure without usedPercent is network error.
        #expect(GrokUsageCLI.parse([#"{"status":"ok","period":"weekly","payAsYouGo":{"mode":"unlimited","usedCents":500}}"#])
                == .state(.notReporting))
        #expect(GrokUsageCLI.parse([#"{"status":"ok","period":"weekly","partialFailure":"upstream timeout"}"#])
                == .state(.failed(.network)))

        // Malformed percent, unknown period, malformed reset date, non-JSON garbage fail closed as schemaChanged.
        for bad in [
            "",
            "not json",
            #"{"status":"ok","period":"weekly","usedPercent":105}"#,
            #"{"status":"ok","period":"weekly","usedPercent":-1}"#,
            #"{"status":"ok","period":"quarterly","usedPercent":20}"#,
            #"{"status":"ok","usedPercent":20}"#,
            #"{"status":"ok","period":"weekly","usedPercent":20,"resetsAt":"soon"}"#,
        ] {
            #expect(GrokUsageCLI.parse([bad]) == .state(.unavailable(.schemaChanged)), "input: \(bad)")
        }

        // Sign-in and rate-limit text/status map cleanly without retaining raw message text.
        #expect(GrokUsageCLI.parse(["Not signed in. Run `grok login`."]) == .state(.unavailable(.noSignIn)))
        #expect(GrokUsageCLI.parse([#"{"status":"error","message":"Session expired"}"#]) == .state(.unavailable(.signInExpired)))
        #expect(GrokUsageCLI.parse([#"{"status":"error","error":"HTTP 401 unauthorized"}"#]) == .state(.failed(.signInRejected)))
        #expect(GrokUsageCLI.parse([#"{"status":"error","error":"429 too many requests"}"#]) == .state(.failed(.rateLimited)))
    }

    @Test("Grok 2.x CLI process failure outcomes map cleanly")
    func grok2ProcessFailures() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/grok-home/.grok/auth.json"] = Self.cursorSessionAuth.data(using: .utf8)

        let cases: [(UsageProcessResult, UsageState)] = [
            (UsageProcessResult(lines: [], outcome: .timedOut), .failed(.timeout)),
            (UsageProcessResult(lines: [], outcome: .cancelled), .failed(.refused)),
            (UsageProcessResult(lines: [], outcome: .outputLimit), .unavailable(.schemaChanged)),
            (UsageProcessResult(lines: [], outcome: .exited(1), stderrState: .unavailable(.noSignIn)), .unavailable(.noSignIn)),
            (UsageProcessResult(lines: ["Not signed in"], outcome: .exited(1)), .unavailable(.noSignIn)),
            (UsageProcessResult(lines: [], outcome: .exited(1)), .failed(.refused)),
        ]
        for (reply, expected) in cases {
            let runner = SpyGrokRunner(reply: reply)
            let row = GrokUsageCollector(
                enabled: true, http: http, credentials: creds, runner: runner, cli: Self.grokCLI,
                home: home, now: { Date(timeIntervalSince1970: 1_700_000_000) }
            ).collect().first
            #expect(row?.state == expected)
        }
        #expect(http.requests.isEmpty)
    }
}

@Suite("Sign-in reason text")
struct SignInReasonTests {
    @Test("noSignIn names the provider; signInExpired names the CLI command")
    func reasons() {
        #expect(UsageText.problem(.noSignIn, provider: .grok)
            == L10n.string(.usageReasonNoSignIn, language: L10n.language, ["Grok"]))
        #expect(UsageText.problem(.signInExpired, provider: .gemini).contains("gemini"))
        #expect(UsageText.cliCommand(.cursor) == "cursor-agent login")
        #expect(UsageText.cliCommand(.antigravity) == "agy")
    }

    @Test("signInRejected names the tool's own login command")
    func signInRejected() {
        #expect(UsageText.problem(.signInRejected, provider: .devin)
            == L10n.string(.usageReasonSignInRejected, language: L10n.language, ["devin auth login"]))
        #expect(UsageText.cliCommand(.claude) == "claude auth login")
        #expect(UsageText.cliCommand(.codex) == "codex login")
        #expect(UsageText.cliCommand(.cursor) == "cursor-agent login")
        #expect(UsageText.cliCommand(.grok) == "grok login")
        #expect(UsageText.cliCommand(.gemini) == "gemini")
        #expect(UsageText.cliCommand(.antigravity) == "agy")
        #expect(UsageText.cliCommand(.devin) == "devin auth login")
        #expect(UsageText.cliCommand(.opencode) == "opencode auth login")
    }

    @Test("snapshot JSON encodes signInRejected")
    func signInRejectedSnapshot() throws {
        let row = AccountUsage(id: "devin:current", provider: .devin, accountRef: "current",
                               label: "Devin", plan: nil, windows: [],
                               state: .failed(.signInRejected), readAt: Date(), toolVersion: nil)
        let snapshot = UsageSnapshot(usages: [row], generatedAt: Date(), showEmails: true)
        #expect(String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self)
            .contains("\"problem\":\"signInRejected\""))
    }
}


final class FakeGeminiClientFinder: GeminiOAuthClientFinding, @unchecked Sendable {
    var client: (id: String, secret: String)?
    init(_ client: (id: String, secret: String)? = nil) { self.client = client }
    func client(for cli: URL?) -> (id: String, secret: String)? { client }
}

/// Synthetic OAuth client shapes, assembled at runtime so no source literal looks like a credential.
private enum FakeGoogleClient {
    static let host = ["apps", "googleusercontent", "com"].joined(separator: ".")
    static func id(_ prefix: String) -> String { "\(prefix).\(host)" }
    static let secret = ["GOCSPX", String(repeating: "x", count: 28)].joined(separator: "-")
}

@Suite("Gemini token refresh")
struct GeminiRefreshTests {
    private let home = URL(fileURLWithPath: "/tmp/gemini-refresh-home")
    private let expiredFile = #"{"access_token":"old","expiry_date":1,"refresh_token":"r1"}"#
    private let assist = #"{"cloudaicompanionProject":"p"}"#
    private let quota = #"{"buckets":[{"modelId":"g","remainingFraction":0.5,"resetTime":"2023-11-20T00:00:00Z"}]}"#
    private let client = (id: FakeGoogleClient.id("1-abc"), secret: FakeGoogleClient.secret)

    private func collector(_ http: SpyTransport, _ creds: SpyCredentials,
                           allowed: Bool = true,
                           finder: GeminiOAuthClientFinding = FakeGeminiClientFinder(nil),
                           cache: GeminiAccessTokenCache = GeminiAccessTokenCache()) -> GeminiUsageCollector {
        GeminiUsageCollector(enabled: true, http: http, credentials: creds,
                             runner: FakeUsageRunner(), home: home,
                             refreshAllowed: allowed, cli: URL(fileURLWithPath: "/x/@google/gemini-cli/bin/gemini"),
                             clientFinder: finder, tokenCache: cache,
                             now: { Date(timeIntervalSince1970: 1_700_000_000) })
    }

    @Test("expired token exchanges once and reuses the cache; different refresh key re-exchanges")
    func exchangeAndCache() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/gemini-refresh-home/.gemini/oauth_creds.json"] = expiredFile.data(using: .utf8)
        let cache = GeminiAccessTokenCache()
        let finder = FakeGeminiClientFinder(client)
        http.queue = [
            UsageHTTPResponse(status: 200, body: #"{"access_token":"new-access","expires_in":3600,"refresh_token":"ignored"}"#.data(using: .utf8)!),
            UsageHTTPResponse(status: 200, body: assist.data(using: .utf8)!),
            UsageHTTPResponse(status: 200, body: quota.data(using: .utf8)!),
        ]
        let first = collector(http, creds, finder: finder, cache: cache).collect().first
        #expect(first?.state == .ok)
        #expect(http.requests.count == 3)
        #expect(http.requests[0].url.host == "oauth2.googleapis.com")
        let form = String(decoding: http.requests[0].body ?? Data(), as: UTF8.self)
        #expect(form.contains("grant_type=refresh_token") && form.contains("client_id=\(FakeGoogleClient.id("1-abc"))"))
        #expect(http.requests[1].headers["Authorization"] == "Bearer new-access")
        // second collect inside the lifetime: cached token, no new exchange
        http.queue = [
            UsageHTTPResponse(status: 200, body: assist.data(using: .utf8)!),
            UsageHTTPResponse(status: 200, body: quota.data(using: .utf8)!),
        ]
        let second = collector(http, creds, finder: finder, cache: cache).collect().first
        #expect(second?.state == .ok && http.requests.count == 5)
        // a different refresh token keys a different cache entry → re-exchange
        creds.files["/tmp/gemini-refresh-home/.gemini/oauth_creds.json"] =
            #"{"access_token":"old","expiry_date":1,"refresh_token":"r2"}"#.data(using: .utf8)
        http.queue = [
            UsageHTTPResponse(status: 200, body: #"{"access_token":"newer","expires_in":3600}"#.data(using: .utf8)!),
            UsageHTTPResponse(status: 200, body: assist.data(using: .utf8)!),
            UsageHTTPResponse(status: 200, body: quota.data(using: .utf8)!),
        ]
        _ = collector(http, creds, finder: finder, cache: cache).collect()
        #expect(http.requests.count == 8)
    }

    @Test("exchange 400 reports signInExpired; no client or no permission sends zero requests")
    func failureModes() {
        let http = SpyTransport(); let creds = SpyCredentials()
        creds.files["/tmp/gemini-refresh-home/.gemini/oauth_creds.json"] = expiredFile.data(using: .utf8)
        http.queue = [UsageHTTPResponse(status: 400, body: Data())]
        #expect(collector(http, creds, finder: FakeGeminiClientFinder(client)).collect().first?.state
                == .unavailable(.signInExpired))
        #expect(http.requests.count == 1)
        http.queue = []
        #expect(collector(http, creds).collect().first?.state == .unavailable(.signInExpired))
        #expect(http.requests.count == 1)
        #expect(collector(http, creds, allowed: false,
                        finder: FakeGeminiClientFinder(client)).collect().first?.state
                == .unavailable(.signInExpired))
        #expect(http.requests.count == 1)
    }
}

@Suite("Gemini OAuth client scan")
struct GeminiOAuthScanTests {
    /// Returns (cli path, gcli- tree root) — the caller defers removal of the root.
    private func package(_ files: [(name: String, body: String, sizePad: Int)]) throws -> (URL, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("gcli-\(UUID().uuidString)")
        let dir = root.appendingPathComponent("@google/gemini-cli")
        let bundle = dir.appendingPathComponent("bundle")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        for f in files {
            let target = bundle.appendingPathComponent(f.name)
            try f.body.write(to: target, atomically: true, encoding: .utf8)
            if f.sizePad > 0 {
                // Only the size matters — extend with zeros instead of materializing MBs.
                let fd = open(target.path, O_WRONLY)
                precondition(fd >= 0)
                precondition(ftruncate(fd, off_t(f.body.utf8.count + f.sizePad)) == 0)
                close(fd)
            }
        }
        return (dir.appendingPathComponent("bin/gemini"), root)
    }

    private let id = FakeGoogleClient.id("123-abc")
    private let secret = FakeGoogleClient.secret

    @Test("three identical copies are accepted and cached")
    func identical() throws {
        let body = #"var OAUTH_CLIENT_ID = "\#(id)"; var OAUTH_CLIENT_SECRET = "\#(secret)";"#
        let (cli, root) = try package([("a.js", body, 0), ("b.js", body, 0), ("c.js", body, 0)])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(GeminiOAuthClientFinder().client(for: cli)?.id == id)
    }

    @Test("an in-place bundle rewrite is rescanned by the same finder")
    func rescansInPlaceUpdate() throws {
        let (cli, root) = try package([("a.js", #"OAUTH_CLIENT_ID = "\#(id)"; OAUTH_CLIENT_SECRET = "\#(secret)";"#, 0)])
        defer { try? FileManager.default.removeItem(at: root) }
        let finder = GeminiOAuthClientFinder()
        #expect(finder.client(for: cli)?.id == id)
        let file = cli.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("bundle/a.js")
        let other = FakeGoogleClient.id("456-def")
        try #"OAUTH_CLIENT_ID = "\#(other)"; OAUTH_CLIENT_SECRET = "\#(secret)";"#
            .write(to: file, atomically: false, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)],
                                              ofItemAtPath: file.path)
        #expect(finder.client(for: cli)?.id == other)
        // a replacement file with the same name, size and mtime (npm's fixed mtime) still rescans
        let third = FakeGoogleClient.id("789-ghi")
        let kept = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        try FileManager.default.removeItem(at: file)
        try #"OAUTH_CLIENT_ID = "\#(third)"; OAUTH_CLIENT_SECRET = "\#(secret)";"#
            .write(to: file, atomically: false, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: try #require(kept)], ofItemAtPath: file.path)
        #expect(finder.client(for: cli)?.id == third)
    }

    @Test("two different values or malformed shapes are rejected")
    func rejects() throws {
        let a = #"OAUTH_CLIENT_ID = "\#(id)"; OAUTH_CLIENT_SECRET = "\#(secret)";"#
        let b = #"OAUTH_CLIENT_ID = "\#(FakeGoogleClient.id("999-zzz"))"; OAUTH_CLIENT_SECRET = "\#(secret)";"#
        let bad = #"OAUTH_CLIENT_ID = "not-an-id"; OAUTH_CLIENT_SECRET = "not-a-secret";"#
        let (cliAB, rootAB) = try package([("a.js", a, 0), ("b.js", b, 0)])
        defer { try? FileManager.default.removeItem(at: rootAB) }
        #expect(GeminiOAuthClientFinder().client(for: cliAB) == nil)
        let (cliBad, rootBad) = try package([("a.js", bad, 0)])
        defer { try? FileManager.default.removeItem(at: rootBad) }
        #expect(GeminiOAuthClientFinder().client(for: cliBad) == nil)
        // an oversized file is skipped — the valid pair in the small file still wins
        let (cli, root) = try package([("big.js", bad, 33 * 1024 * 1024), ("a.js", a, 0)])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(GeminiOAuthClientFinder().client(for: cli)?.id == id)
    }
}


@Suite("Gemini refresh consent pair")
struct GeminiConsentPairTests {
    @Test("extra entry pairs with the provider; unknown values never enable providers")
    func pair() {
        // grant stores the pair; the extra entry alone can never enable the provider
        let granted = SwitcherSettings(usageConnections: ["gemini", "gemini.tokenRefresh", "gemini.v2"])
        #expect(granted.geminiTokenRefreshAllowed)
        #expect(granted.enabledUsageProviders.contains(.gemini))
        let extraOnly = SwitcherSettings(usageConnections: ["gemini.tokenRefresh", "bogus.x"])
        #expect(extraOnly.geminiTokenRefreshAllowed)
        #expect(extraOnly.enabledUsageProviders.isEmpty)
        // revoke removes both — neither entry remains
        let revoked = SwitcherSettings(usageConnections: nil)
        #expect(!revoked.geminiTokenRefreshAllowed)
        #expect(revoked.enabledUsageProviders.isEmpty)
    }
}


@Suite("usageConnections persistence")
struct UsageConnectionsValueTests {
    @Test("gemini grant pairs the refresh entry; unrelated toggles preserve it")
    func builder() {
        #expect(SwitcherSettings.usageConnectionsValue(providers: [.gemini], geminiTokenRefresh: true)
                == ["gemini", "gemini.tokenRefresh", "gemini.v2"])
        #expect(SwitcherSettings.usageConnectionsValue(providers: [.gemini, .grok], geminiTokenRefresh: true)
                == ["gemini", "gemini.tokenRefresh", "gemini.v2", "grok", "grok.v2"])
        #expect(SwitcherSettings.usageConnectionsValue(providers: [], geminiTokenRefresh: false) == nil)
        #expect(SwitcherSettings.usageConnectionsValue(providers: [.grok], geminiTokenRefresh: true)
                == ["grok", "grok.v2"])
        #expect(SwitcherSettings.usageConnectionsValue(providers: [.gemini], geminiTokenRefresh: false)
                == ["gemini", "gemini.v2"])
    }
}


@Suite("Gemini retired individual")
struct GeminiRetiredTests {
    private let home = URL(fileURLWithPath: "/tmp/gemini-retired-home")
    private func collector(_ http: SpyTransport) -> GeminiUsageCollector {
        let creds = SpyCredentials()
        creds.files["/tmp/gemini-retired-home/.gemini/oauth_creds.json"] =
            #"{"access_token":"t1","expiry_date":9999999999999}"#.data(using: .utf8)
        return GeminiUsageCollector(enabled: true, http: http, credentials: creds,
                                    runner: FakeUsageRunner(), home: home)
    }
    private func send(_ body: String) -> (state: UsageState?, calls: Int) {
        let http = SpyTransport()
        http.queue = [UsageHTTPResponse(status: 200, body: body.data(using: .utf8)!)]
        return (collector(http).collect().first?.state, http.requests.count)
    }

    @Test("UNSUPPORTED_CLIENT ineligible tier is notEligible, one request, no quota call")
    func retired() {
        let (state, calls) = send(#"{"allowedTiers":[],"ineligibleTiers":[{"tierId":"free-tier","reasonCode":"UNSUPPORTED_CLIENT","reasonMessage":"x"}]}"#)
        #expect(state == .unavailable(.notEligible) && calls == 1)
    }

    @Test("no project and no such reason is notReporting")
    func notReporting() {
        let (state, calls) = send(#"{"allowedTiers":[],"ineligibleTiers":[{"tierId":"free-tier","reasonCode":"OTHER"}]}"#)
        #expect(state == .notReporting && calls == 1)
    }

    @Test("non-object body is schemaChanged")
    func nonObject() {
        let (state, _) = send(#"["not","an","object"]"#)
        #expect(state == .unavailable(.schemaChanged))
    }

    @Test("an invalid project, a current tier without a project, or no tier list is schemaChanged")
    func otherProjectlessShapes() {
        for body in [#"{"cloudaicompanionProject":42,"currentTier":{"id":"standard-tier"}}"#,
                     #"{"currentTier":{"id":"standard-tier"},"allowedTiers":[]}"#,
                     #"{"cloudaicompanionProject":null,"allowedTiers":[]}"#,
                     #"{"somethingElse":true}"#] {
            let (state, calls) = send(body)
            #expect(state == .unavailable(.schemaChanged) && calls == 1, "\(body)")
        }
    }

    @Test("reason strings: Gemini-retired vs generic notEligible")
    func text() {
        #expect(UsageText.problem(.notEligible, provider: .gemini)
            == L10n.string(.usageReasonGeminiRetired, language: L10n.language))
        #expect(UsageText.problem(.notEligible, provider: .grok)
            == L10n.string(.usageReasonNotEligible, language: L10n.language, ["Grok"]))
    }
}

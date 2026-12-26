import Foundation
import Testing
@testable import SwitcherCore

@Suite("What an HTTP status says")
struct UsageHTTPStatusTests {
    /// The places that read a status, each through its real collector with nothing started or sent.
    enum Tool: String, CaseIterable, Sendable {
        case cursor, grok, geminiToken, geminiProject, geminiQuota, devin, openCode, copilot
    }

    static let home = URL(fileURLWithPath: "/tmp/http-status")
    static let tool = URL(fileURLWithPath: "/usr/bin/true")
    private struct Client: GeminiOAuthClientFinding {
        func client(for cli: URL?) -> (id: String, secret: String)? { (id: "c", secret: "s") }
    }

    /// `tool`'s reading when the request under test is answered with `status`.
    static func state(_ tool: Tool, _ status: Int) -> UsageState? {
        let runner = FakeUsageRunner(), http = SpyTransport(), credentials = SpyCredentials(), cursor = FakeUsageHTTP()
        func file(_ path: String, _ text: String) { credentials.files[home.appendingPathComponent(path).path] = Data(text.utf8) }
        func says(_ line: String) { runner.respond = { _ in UsageProcessResult(lines: [line], outcome: .exited(0)) } }
        let answer = UsageHTTPResponse(status: status, body: Data("{}".utf8))
        http.queue = [answer]
        switch tool {
        case .cursor:
            says("token")
            cursor.respond = { _ in (status, Data("{}".utf8)) }
            return CursorUsageCollector(enabled: true, runner: runner, http: cursor, home: home,
                                        credentials: credentials).collect().first?.state
        case .grok:
            file(".grok/auth.json", #"{"https://auth.x.ai::a":{"key":"k1","user_id":"u1"}}"#)
            return GrokUsageCollector(enabled: true, http: http, credentials: credentials, runner: runner, cli: nil,
                                      home: home, environment: [:]).collect().first?.state
        case .geminiToken, .geminiProject, .geminiQuota:
            let expiry = tool == .geminiToken ? 1 : 9_999_999_999_999
            says(#"{"serverName":"main-account","token":{"accessToken":"a","expiresAt":\#(expiry),"refreshToken":"r"}}"#)
            if tool == .geminiQuota {
                http.queue = [UsageHTTPResponse(status: 200, body: Data(#"{"cloudaicompanionProject":"p"}"#.utf8)), answer]
            }
            return GeminiUsageCollector(enabled: true, http: http, credentials: credentials, runner: runner, home: home,
                                        refreshAllowed: true, clientFinder: Client()).collect().first?.state
        case .devin:
            file(".local/share/devin/credentials.toml", #"api_key = "d1""#)
            says("devin 2.3.4")
            return DevinUsageCollector(enabled: true, http: http, credentials: credentials, runner: runner, cli: Self.tool,
                                       clientVersion: "1.0", home: home).collect().first?.state
        case .openCode:
            file(".local/share/opencode/auth.json", #"{"opencode-go":{"type":"api","key":"sk-1"}}"#)
            return OpenCodeUsageCollector(enabled: true, http: http, credentials: credentials, home: home).collect().first?.state
        case .copilot:
            says("gho_x")
            return CopilotUsageCollector(enabled: true, http: http, runner: runner, cli: Self.tool,
                                         home: home).collect().first?.state
        }
    }

    @Test("each status has one meaning")
    func statuses() {
        let want: [(Int, UsageHTTPStatus)] = [
            (200, .ok), (204, .changed), (302, .changed), (400, .changed), (401, .signInRefused), (403, .forbidden),
            (404, .changed), (405, .changed), (408, .timedOut), (409, .changed), (410, .changed), (429, .rateLimited),
            (499, .serverError), (500, .serverError), (501, .changed), (502, .serverError), (503, .serverError), (599, .serverError),
        ]
        for (code, status) in want { #expect(UsageHTTPStatus(code) == status, "\(code)") }
        #expect(UsageHTTPStatus(200).state() == nil)
        #expect(UsageHTTPStatus(403).state() == .failed(.signInRejected))
        // Only a 403 is a tool's own to name.
        #expect(UsageHTTPStatus(403).state(forbidden: .notReporting) == .notReporting)
        #expect(UsageHTTPStatus(503).state(forbidden: .notReporting) == .failed(.serverError))
    }

    @Test("every tool says the same about the same answer", arguments: Tool.allCases)
    func everyToolSaysTheSame(tool: Tool) {
        #expect(Self.state(tool, 503) == .failed(.serverError))
        // GitHub answers 404 instead of saying that a sign-in may not see something.
        #expect(Self.state(tool, 404) == (tool == .copilot ? .failed(.signInRejected) : .unavailable(.schemaChanged)))
        #expect(Self.state(tool, 501) == .unavailable(.schemaChanged))
        #expect(Self.state(tool, 302) == .unavailable(.schemaChanged))
        #expect(Self.state(tool, 408) == .failed(.timeout))
        #expect(Self.state(tool, 429) == .failed(.rateLimited))
        // Google answers a refresh token it no longer takes with either of these.
        #expect(Self.state(tool, 401) == (tool == .geminiToken ? .unavailable(.signInExpired) : .failed(.signInRejected)))
        #expect(Self.state(tool, 400) == .unavailable(tool == .geminiToken ? .signInExpired : .schemaChanged))
    }

    @Test("a token in an answer that is not a 200 is not used")
    func onlyAGoodAnswerHoldsAToken() {
        let runner = FakeUsageRunner(), http = SpyTransport()
        runner.respond = { _ in
            UsageProcessResult(lines: [#"{"serverName":"main-account","token":{"accessToken":"a","expiresAt":1,"refreshToken":"r"}}"#],
                               outcome: .exited(0))
        }
        http.queue = [UsageHTTPResponse(status: 404, body: Data(#"{"access_token":"b","expires_in":3600}"#.utf8))]
        let usage = GeminiUsageCollector(enabled: true, http: http, credentials: SpyCredentials(), runner: runner, home: Self.home,
                                         refreshAllowed: true, clientFinder: Client()).collect().first
        #expect(usage?.state == .unavailable(.schemaChanged) && http.requests.count == 1)
    }

    @Test("a 403 is each tool's own", arguments: Tool.allCases)
    func forbiddenIsEachToolsOwn(tool: Tool) {
        let want: UsageState = switch tool {
        case .openCode: .notReporting
        case .copilot: .unavailable(.notEligible)
        default: .failed(.signInRejected)
        }
        #expect(Self.state(tool, 403) == want)
    }

    @Test("a billing read keeps its own words",
          arguments: [(401, APICostReadState.keyRejected), (403, .notEligible), (404, .schemaChanged),
                      (408, .network), (429, .rateLimited), (503, .network)])
    func aBillingReadKeepsItsOwnWords(status: Int, want: APICostReadState) {
        let http = SpyTransport()
        http.queue = [UsageHTTPResponse(status: status, body: Data("{}".utf8))]
        #expect(APICostReader(http: http).read(vendor: .openai, key: "k") == want)
    }
}

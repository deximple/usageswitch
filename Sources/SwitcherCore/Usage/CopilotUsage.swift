import CryptoKit
import Foundation

/// GitHub Copilot usage adapter. The token comes out of `gh auth token` (gh's own
/// keychain lookup — the token never touches this app's credential readers or any
/// file we control); the quota read itself is a plain GET to the FIXED
/// api.github.com /copilot_internal/user endpoint through the hardened transport —
/// allowlist, 1 MiB cap, no redirects. `gh` is never used to make the API call.
/// Read-only: a token ask is free, the quota GET is a billing-metadata read, and
/// nothing here writes, signs in, or refreshes credentials.
public struct CopilotUsageCollector: Sendable {
    public static let rowID = "copilot:current"
    public static let rowAccountRef = "current"
    private static let endpoint = URL(string: "https://api.github.com/copilot_internal/user")!
    private static let quotaScopes = ["chat", "completions", "premium_interactions"]

    private let enabled: Bool
    private let http: any UsageHTTPTransport
    private let runner: any UsageProcessRunner
    private let cli: URL?
    private let home: URL
    private let environment: [String: String]
    private let now: @Sendable () -> Date

    public init(enabled: Bool, http: any UsageHTTPTransport,
                runner: any UsageProcessRunner, cli: URL?,
                home: URL = FileManager.default.homeDirectoryForCurrentUser,
                environment: [String: String] = [:],
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.enabled = enabled; self.http = http; self.runner = runner; self.cli = cli
        self.home = home; self.environment = environment; self.now = now
    }

    private struct NoToken: Error { let state: UsageState }

    /// `gh auth token` prints the OAuth token gh already holds (keychain on macOS,
    /// hosts.yml elsewhere). One line, nothing else — anything more is treated as a
    /// schema change, never as a partial token. gh that gave no answer said nothing about
    /// the sign-in: that keeps its own reason.
    private func authToken(from cli: URL) -> Result<String, NoToken> {
        let result = runner.run(UsageProcessRequest(
            executable: cli,
            // Always github.com: without a host gh answers for its default one, which can be an
            // enterprise server — and that token must never go to api.github.com.
            arguments: ["auth", "token", "--hostname", "github.com"],
            environment: UsageChildEnvironment.make(for: cli, home: home),
            workingDirectory: home, stdinLines: nil,
            maxOutputBytes: 4096, timeout: 10))
        switch result.outcome {
        case .timedOut: return .failure(NoToken(state: .failed(.timeout)))
        case .failedToStart: return .failure(NoToken(state: UsageProcessResult.startFailure(of: cli)))
        case .cancelled, .outputLimit: return .failure(NoToken(state: .failed(.refused)))
        case .exited, .stopped: break
        }
        guard case .exited(0) = result.outcome, result.lines.count == 1,
              let token = UsageJSON.token(result.lines.first) else {
            return .failure(NoToken(state: .unavailable(.noSignIn)))
        }
        return .success(token)
    }

    public func collect() -> [AccountUsage] {
        var mark: String?
        func finish(_ state: UsageState, _ windows: [UsageWindow] = []) -> AccountUsage {
            var row = AccountUsage(id: Self.rowID, provider: .copilot, accountRef: Self.rowAccountRef,
                                   label: "GitHub Copilot", plan: nil, windows: windows,
                                   state: state, readAt: now(), toolVersion: nil)
            row.signInMark = mark
            return row
        }
        guard enabled else { return [] }
        guard let cli else { return [finish(.unavailable(.cliMissing))] }
        let token: String
        switch authToken(from: cli) {
        case .success(let read): token = read
        case .failure(let failure): return [finish(failure.state)]
        }
        mark = UsageSignInMark.of(.copilot, token)

        let request = UsageHTTPRequest(url: Self.endpoint, method: .get,
            headers: ["Authorization": "token \(token)",
                      "Accept": "application/vnd.github+json",
                      "X-GitHub-Api-Version": "2022-11-28"],
            timeout: 10)
        guard let r = http.send(request) else { return [finish(.failed(.network))] }
        // 404: how GitHub says that a sign-in may not see something, here one without the permission.
        if r.status == 404 { return [finish(.failed(.signInRejected))] }
        // 403: Copilot not on this account/plan — a statement about eligibility, not a bad sign-in.
        if let state = UsageHTTPStatus(r.status).state(forbidden: .unavailable(.notEligible)) { return [finish(state)] }

        guard let root = UsageJSON.object(r.body) else {
            return [finish(.unavailable(.schemaChanged))]
        }
        return [read(root, finish: finish)]
    }

    private func read(_ root: [String: Any],
                      finish: (UsageState, [UsageWindow]) -> AccountUsage) -> AccountUsage {
        let reset = UsageJSON.resetDateISO(root["quota_reset_date_utc"])
        guard let snapshots = root["quota_snapshots"] as? [String: Any],
              !snapshots.isEmpty else {
            return finish(.unavailable(.schemaChanged), [])
        }
        let tokenBasedBilling = (root["token_based_billing"] as? Bool) == true
        var windows: [UsageWindow] = []
        for scope in Self.quotaScopes {
            guard let raw = snapshots[scope] else { continue }
            guard let w = raw as? [String: Any] else {
                return finish(.unavailable(.schemaChanged), [])
            }
            // Unlimited pools carry no percentage; pools without quota aren't windows.
            if (w["unlimited"] as? Bool) == true { continue }
            if (w["has_quota"] as? Bool) == false { continue }
            guard let remaining = UsageJSON.percent(w["percent_remaining"]) else {
                return finish(.unavailable(.schemaChanged), [])
            }
            // Token-based billing seats can retain a full legacy 100%-remaining quota and zero
            // credits_used even while reporting positive overage_count. Never publish a fake 0% used bar.
            if Self.isContradictoryZeroUsage(w, percentRemaining: remaining,
                                             tokenBasedBilling: tokenBasedBilling) {
                continue
            }
            windows.append(UsageWindow(scope: scope, durationMinutes: 43200,
                                       usedPercent: 100 - remaining, resetsAt: reset))
        }
        // Opaque login fingerprint — same treatment as Codex's identityKey: SHA256 of the
        // login, memory only, never persisted. Lets retention/pace tell two sign-ins apart.
        let identityKey = UsageJSON.string(root["login"]).map { login in
            SHA256.hash(data: Data("copilot|\(login.lowercased())".utf8))
                .map { String(format: "%02x", $0) }.joined()
        }
        let plan = UsageJSON.string(root["copilot_plan"])
        if windows.isEmpty {
            // Snapshots under names this build doesn't know are a changed format, not "no usage"
            // (audit B2-U-01).
            let knowsOne = Self.quotaScopes.contains { snapshots[$0] != nil }
            return finish(knowsOne ? .notReporting : .unavailable(.schemaChanged), [])
        }
        var row = finish(.ok, windows)
        row.plan = plan
        row.authentication = .subscription
        row.identityKey = identityKey
        return row
    }

    private static func isContradictoryZeroUsage(_ snapshot: [String: Any],
                                                 percentRemaining: Double,
                                                 tokenBasedBilling: Bool) -> Bool {
        guard tokenBasedBilling || (snapshot["token_based_billing"] as? Bool) == true,
              percentRemaining == 100,
              let overage = UsageJSON.double(snapshot["overage_count"]), overage > 0,
              let creditsUsed = UsageJSON.double(snapshot["credits_used"]), creditsUsed == 0,
              let entitlement = UsageJSON.double(snapshot["entitlement"]), entitlement > 0,
              let remaining = UsageJSON.double(snapshot["remaining"] ?? snapshot["quota_remaining"]),
              remaining == entitlement
        else { return false }
        return true
    }
}

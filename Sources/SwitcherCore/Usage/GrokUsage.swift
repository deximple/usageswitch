import Foundation

/// Grok CLI usage adapter.
/// - For Grok 1.x sign-ins (`https://auth.x.ai` in `~/.grok/auth.json` or `GROK_HOME`),
///   GETs xAI's CLI billing endpoint directly.
/// - For Grok 2.x Cursor OIDC sign-ins (`cursor::session` / `oidc_issuer: https://cursor.com`),
///   never sends the Cursor token to xAI and instead runs `grok usage --json` via the
///   bounded process runner so `grok` reads quota through its own session.
/// Never refreshes xAI tokens, never reads untrusted auth origins, and never falls back to
/// monetary fields (`payAsYouGo` / limits) for quota.
public struct GrokUsageCollector: Sendable {
    public static let rowID = "grok:current"
    public static let rowAccountRef = "current"
    private static let endpoint = URL(string: "https://cli-chat-proxy.grok.com/v1/billing")!
    private static let authPrefix = "https://auth.x.ai"

    private let enabled: Bool
    private let http: any UsageHTTPTransport
    private let credentials: any UsageCredentialReading
    private let runner: any UsageProcessRunner
    private let cli: URL?
    private let home: URL
    private let environment: [String: String]
    private let workingDirectory: URL
    private let now: @Sendable () -> Date

    public init(enabled: Bool, http: any UsageHTTPTransport,
                credentials: any UsageCredentialReading,
                runner: any UsageProcessRunner = SystemUsageProcessRunner(),
                cli: URL? = nil,
                home: URL = FileManager.default.homeDirectoryForCurrentUser,
                environment: [String: String] = [:],
                workingDirectory: URL = FileManager.default.temporaryDirectory,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.enabled = enabled
        self.http = http
        self.credentials = credentials
        self.runner = runner
        self.cli = cli
        self.home = home
        self.environment = environment
        self.workingDirectory = workingDirectory
        self.now = now
    }

    private var authFile: URL {
        if let g = environment["GROK_HOME"], g.hasPrefix("/") {
            return URL(fileURLWithPath: g).appendingPathComponent("auth.json")
        }
        return home.appendingPathComponent(".grok/auth.json")
    }

    /// Only `https://auth.x.ai`-origin entries may supply an xAI billing token, and only
    /// Cursor OIDC entries (`cursor::session` / `https://(*. )cursor.com`) delegate to
    /// `grok usage --json`. Unknown origins and ambiguous duplicate xAI entries fail closed.
    enum AuthLookup {
        case xaiToken(key: String, userID: String?)
        case cursorCLI
        case expired
        case none
    }

    static func isCursorIssuer(_ raw: Any?) -> Bool {
        guard let text = UsageJSON.string(raw),
              let components = URLComponents(string: text),
              components.scheme?.lowercased() == "https",
              components.user == nil, components.password == nil,
              components.port == nil,
              let host = components.host?.lowercased(), !host.isEmpty else { return false }
        return host == "cursor.com" || host.hasSuffix(".cursor.com")
    }

    private func inspectAuth(_ data: Data?) -> AuthLookup {
        guard let data, let object = UsageJSON.object(data) else { return .none }

        var sawExpired = false
        var xaiEntries: [(key: String, userID: String?, expiry: Date?)] = []
        var cursorEntries: [(expiry: Date?, hasRefresh: Bool)] = []

        for (entryKey, rawValue) in object {
            guard let entry = rawValue as? [String: Any] else { continue }

            let issuerIsCursor = Self.isCursorIssuer(entry["oidc_issuer"])
            let keyIsCursor = entryKey == "cursor::session" || entryKey.hasPrefix("cursor::")
            if issuerIsCursor || (keyIsCursor && entry["oidc_issuer"] == nil) {
                let hasToken = UsageJSON.token(entry["key"]) != nil
                let hasRefresh = UsageJSON.token(entry["refresh_token"]) != nil
                guard hasToken || hasRefresh else { continue }
                let expiry = entry["expires_at"].flatMap { UsageJSON.expiryDate($0) }
                if !hasRefresh, let raw = entry["expires_at"] {
                    guard let parsed = UsageJSON.expiryDate(raw), parsed > now() else {
                        sawExpired = true
                        continue
                    }
                }
                cursorEntries.append((expiry, hasRefresh))
                continue
            }

            // Exactly "https://auth.x.ai" or that prefix plus "::" — a lookalike host fails.
            guard entryKey == Self.authPrefix || entryKey.hasPrefix(Self.authPrefix + "::"),
                  let tokenKey = UsageJSON.token(entry["key"]) else { continue }
            var expiry: Date?
            if let raw = entry["expires_at"] {
                // Skip near-expiry tokens rather than refreshing credentials.
                guard let parsed = UsageJSON.expiryDate(raw), parsed > now().addingTimeInterval(300) else {
                    sawExpired = true
                    continue
                }
                expiry = parsed
            }
            xaiEntries.append((tokenKey, UsageJSON.plainID(entry["user_id"]), expiry))
        }

        if !cursorEntries.isEmpty {
            if xaiEntries.count == 1, let xai = xaiEntries.first,
               let xaiExpiry = xai.expiry,
               let latestCursorExpiry = latestExpiry(in: cursorEntries),
               xaiExpiry > latestCursorExpiry {
                return .xaiToken(key: xai.key, userID: xai.userID)
            }
            return .cursorCLI
        }

        guard xaiEntries.count == 1, let only = xaiEntries.first else {
            return sawExpired && xaiEntries.isEmpty ? .expired : .none
        }
        return .xaiToken(key: only.key, userID: only.userID)
    }

    /// Returns the latest explicit expiry when every Cursor entry states one; nil means at
    /// least one entry has no expiry (treated as non-expiring / preferred over a finite xAI expiry).
    private func latestExpiry(in entries: [(expiry: Date?, hasRefresh: Bool)]) -> Date? {
        var latest: Date?
        for entry in entries {
            guard let expiry = entry.expiry else { return nil }
            if latest == nil || expiry > latest! { latest = expiry }
        }
        return latest
    }

    public func collect() -> [AccountUsage] {
        var mark: String?
        func finish(_ state: UsageState, _ windows: [UsageWindow] = [],
                    plan: String? = nil) -> AccountUsage {
            var row = AccountUsage(id: Self.rowID, provider: .grok, accountRef: Self.rowAccountRef,
                                   label: "Grok", plan: plan, windows: windows,
                                   state: state, readAt: now(), toolVersion: nil)
            row.signInMark = mark
            return row
        }
        guard enabled else { return [] }
        let auth = credentials.read(authFile)
        // The whole file: with a Cursor sign-in the read goes through `grok`, which picks its own entry.
        mark = auth.map { UsageSignInMark.of(.grok, String(decoding: $0, as: UTF8.self)) }
        switch inspectAuth(auth) {
        case .xaiToken(let key, let userID):
            return [collectXAI(key: key, userID: userID, finish: finish)]
        case .cursorCLI:
            return [collectCursorCLI(finish: finish)]
        case .expired:
            return [finish(.unavailable(.signInExpired))]
        case .none:
            return [finish(.unavailable(.noSignIn))]
        }
    }

    private func collectXAI(key: String, userID: String?,
                            finish: (UsageState, [UsageWindow], String?) -> AccountUsage) -> AccountUsage {
        var headers = ["Authorization": "Bearer \(key)",
                       "X-XAI-Token-Auth": "xai-grok-cli",
                       "Accept": "application/json"]
        if let u = userID { headers["x-userid"] = u }
        let request = UsageHTTPRequest(url: Self.endpoint.appending(queryItems: [
            URLQueryItem(name: "format", value: "credits")]),
            method: .get, headers: headers, timeout: 10)
        guard let r = http.send(request) else { return finish(.failed(.network), [], nil) }
        if let state = UsageHTTPStatus(r.status).state() { return finish(state, [], nil) }
        guard let root = UsageJSON.object(r.body) else {
            return finish(.unavailable(.schemaChanged), [], nil)
        }
        let config = (root["config"] as? [String: Any]) ?? root

        if config["creditUsagePercent"] != nil,
           UsageJSON.percent(config["creditUsagePercent"]) == nil {
            // present but invalid — malformed, not "no data"
            return finish(.unavailable(.schemaChanged), [], nil)
        }
        guard let percent = UsageJSON.percent(config["creditUsagePercent"]) else {
            // money-only or absent percentage is not a healthy zero
            return finish(.notReporting, [], nil)
        }
        guard let period = config["currentPeriod"] as? [String: Any],
              let type = UsageJSON.string(period["type"]),
              ["USAGE_PERIOD_TYPE_WEEKLY", "USAGE_PERIOD_TYPE_MONTHLY"].contains(type)
        // A percentage with no period, or one of a kind this build doesn't know, is usage the vendor
        // reports and the app can't place: a changed format, not "no usage" (audit B2-U-01).
        else { return finish(.unavailable(.schemaChanged), [], nil) }
        // an explicit period whose fields are present but malformed is a schema break
        let start = period["start"].flatMap { UsageJSON.resetDateISO($0) }
        let end = period["end"].flatMap { UsageJSON.resetDateISO($0) }
        if period["start"] != nil && start == nil { return finish(.unavailable(.schemaChanged), [], nil) }
        if period["end"] != nil && end == nil { return finish(.unavailable(.schemaChanged), [], nil) }
        if let start, let end, end <= start { return finish(.unavailable(.schemaChanged), [], nil) }
        var duration = type == "USAGE_PERIOD_TYPE_WEEKLY" ? 10080 : 43200
        if let start, let end, end > start {
            duration = Int(end.timeIntervalSince(start) / 60)
        }
        let window = UsageWindow(scope: nil, durationMinutes: duration,
                                 usedPercent: percent, resetsAt: end ?? nil)
        return finish(.ok, [window], nil)
    }

    private func collectCursorCLI(finish: (UsageState, [UsageWindow], String?) -> AccountUsage) -> AccountUsage {
        guard let cli else { return finish(.unavailable(.cliMissing), [], nil) }
        guard !Task.isCancelled else { return finish(.failed(.refused), [], nil) }

        let env = GrokUsageCLI.environment(for: cli, home: home, environment: environment)
        let request = UsageProcessRequest(
            executable: cli,
            arguments: GrokUsageCLI.arguments,
            environment: env,
            workingDirectory: workingDirectory,
            timeout: 30,
            classifyStderr: GrokUsageCLI.classifyStderr
        )
        let result = runner.run(request)
        switch result.outcome {
        case .timedOut:
            return finish(.failed(.timeout), [], nil)
        case .cancelled:
            return finish(.failed(.refused), [], nil)
        case .failedToStart:
            return finish(UsageProcessResult.startFailure(of: cli), [], nil)
        case .outputLimit:
            return finish(.unavailable(.schemaChanged), [], nil)
        case .stopped, .exited(0):
            switch GrokUsageCLI.parse(result.lines) {
            case .reading(let plan, let window):
                return finish(.ok, [window], plan)
            case .state(let state):
                return finish(state, [], nil)
            }
        case .exited:
            if case .state(let state) = GrokUsageCLI.parse(result.lines),
               state != .unavailable(.schemaChanged) {
                return finish(state, [], nil)
            }
            if let state = result.stderrState {
                return finish(state, [], nil)
            }
            return finish(.failed(.refused), [], nil)
        }
    }
}

/// Parsing and process configuration for `grok usage --json` (Grok CLI 2.x Cursor OIDC sign-in).
public enum GrokUsageCLI {
    public static let arguments = ["usage", "--json"]

    public enum ParseResult: Equatable, Sendable {
        case reading(plan: String?, window: UsageWindow)
        case state(UsageState)
    }

    public static func environment(for executable: URL, home: URL,
                                   environment: [String: String] = [:]) -> [String: String] {
        var env = UsageChildEnvironment.make(for: executable, home: home)
        env["BROWSER"] = "/usr/bin/false"
        env.removeValue(forKey: "XAI_API_KEY")
        if let grokHome = environment["GROK_HOME"], grokHome.hasPrefix("/") {
            env["GROK_HOME"] = grokHome
        } else {
            env.removeValue(forKey: "GROK_HOME")
        }
        return env
    }

    /// Parses stdout from `grok usage --json`. Tolerates leading/trailing CLI notice lines
    /// around the JSON object, ignores `payAsYouGo` monetary fields, and fails closed on
    /// absent/invalid percentages or unknown periods.
    public static func parse(_ lines: [String]) -> ParseResult {
        let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty else { return .state(.unavailable(.schemaChanged)) }

        guard let object = jsonObject(from: joined) else {
            return .state(classifyErrorText(joined) ?? .unavailable(.schemaChanged))
        }

        guard let rawStatus = UsageJSON.string(object["status"]) else {
            return .state(.unavailable(.schemaChanged))
        }
        if rawStatus.caseInsensitiveCompare("ok") != .orderedSame {
            let text = [object["error"], object["message"], object["reason"]]
                .compactMap { UsageJSON.string($0) }
                .joined(separator: " ")
            return .state(classifyErrorText(text) ?? .unavailable(.schemaChanged))
        }

        let rawPercent = object["usedPercent"]
        if let rawPercent, !(rawPercent is NSNull), UsageJSON.percent(rawPercent) == nil {
            return .state(.unavailable(.schemaChanged))
        }
        guard let usedPercent = UsageJSON.percent(rawPercent) else {
            if let partial = object["partialFailure"], !(partial is NSNull) {
                return .state(.failed(.network))
            }
            // No percentage is not a healthy zero.
            return .state(.notReporting)
        }

        guard let period = UsageJSON.string(object["period"])?.lowercased(),
              let duration = durationMinutes(for: period) else {
            return .state(.unavailable(.schemaChanged))
        }

        let resetsAt: Date?
        if let rawReset = object["resetsAt"], !(rawReset is NSNull) {
            guard let parsed = UsageJSON.resetDateISO(rawReset) else {
                return .state(.unavailable(.schemaChanged))
            }
            resetsAt = parsed
        } else {
            resetsAt = nil
        }

        let plan = sanitizedPlan(object["plan"])
        let window = UsageWindow(scope: nil, durationMinutes: duration,
                                 usedPercent: usedPercent, resetsAt: resetsAt)
        return .reading(plan: plan, window: window)
    }

    public static let classifyStderr: @Sendable (String) -> UsageState? = { text in
        classifyErrorText(text)
    }

    static func classifyErrorText(_ raw: String) -> UsageState? {
        let lower = raw.lowercased()
        if lower.contains("not signed in") || lower.contains("not logged in")
            || lower.contains("no active session") || lower.contains("login required")
            || lower.contains("please log in") || lower.contains("run `grok login`")
            || lower.contains("run grok login") {
            return .unavailable(.noSignIn)
        }
        if lower.contains("session expired") || lower.contains("token expired")
            || lower.contains("re-authenticate") {
            return .unavailable(.signInExpired)
        }
        if lower.contains("unauthorized") || lower.contains("invalid token")
            || lower.contains("401") || lower.contains("403") || lower.contains("forbidden") {
            return .failed(.signInRejected)
        }
        if lower.contains("rate limit") || lower.contains("too many requests") || lower.contains("429") {
            return .failed(.rateLimited)
        }
        return nil
    }

    private static func durationMinutes(for period: String) -> Int? {
        switch period {
        case "daily": return 1_440
        case "weekly": return 10_080
        case "monthly": return 43_200
        default: return nil
        }
    }

    private static func sanitizedPlan(_ raw: Any?) -> String? {
        guard let text = UsageJSON.string(raw), text.count <= 64 else { return nil }
        guard text.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7f }) else { return nil }
        return text
    }

    private static func jsonObject(from text: String) -> [String: Any]? {
        if let direct = UsageJSON.object(Data(text.utf8)) {
            return direct
        }
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"),
              start < end else { return nil }
        return UsageJSON.object(Data(text[start...end].utf8))
    }
}

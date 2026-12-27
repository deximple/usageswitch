import CryptoKit
import Foundation

/// One HTTPS POST of an empty JSON object, injected so tests never reach the network or see a token.
/// The token only crosses this boundary as the bearer header — it is never stored or logged.
public protocol UsageHTTP: Sendable {
    /// nil when no response arrived (DNS, TLS, timeout).
    func post(url: URL, bearer: String, timeout: TimeInterval) -> (status: Int, body: Data)?
}

public struct SystemUsageHTTP: UsageHTTP {
    private let transport: any UsageHTTPTransport
    public init(transport: any UsageHTTPTransport = SystemUsageHTTPTransport()) {
        self.transport = transport
    }

    public func post(url: URL, bearer: String, timeout: TimeInterval) -> (status: Int, body: Data)? {
        let request = UsageHTTPRequest(
            url: url, method: .post,
            headers: ["Authorization": "Bearer \(bearer)", "Content-Type": "application/json"],
            body: Data("{}".utf8), timeout: timeout)
        guard let response = transport.send(request) else { return nil }
        return (status: response.status, body: response.body)
    }
}

/// Reads windows out of the DashboardService answers. Connect JSON sends int64 fields as strings, so
/// numbers are accepted either way. Only percentages and the billing cycle are read.
public enum CursorUsageParser {
    /// Dashboard pool names mapped from `planUsage.autoPercentUsed`/`apiPercentUsed`.
    public static let cursorModelsScope = "Cursor Models"
    public static let otherModelsScope = "Other Models"

    /// The windows in `usage` (a GetCurrentPeriodUsage body). `merged` is GetPlanInfo's `isMerged`,
    /// nil when that call didn't happen or didn't answer. Returns nil when no percentage is reported.
    /// The result includes the reported total and any valid Cursor Models/Other Models pool
    /// pool percentages. A missing or invalid split does not hide the total; a missing or
    /// invalid total reports no usage.
    /// `merged` is kept for source compatibility only; no pools are inferred.
    public static func windows(usage: Data, merged _: Bool? = nil) -> [UsageWindow]? {
        guard let object = try? JSONSerialization.jsonObject(with: usage) as? [String: Any] else { return nil }
        let start = int64(object["billingCycleStart"])
        let end = int64(object["billingCycleEnd"])
        let delta = start.flatMap { first in end.map { $0.subtractingReportingOverflow(first) } }
        guard delta?.overflow != true else { return nil }
        let duration = delta.flatMap { $0.partialValue > 0 ? Int(exactly: $0.partialValue / 60_000) : nil }
        let resets = end.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) }
        let plan = object["planUsage"] as? [String: Any] ?? [:]
        let fields = [percent(plan["autoPercentUsed"]), percent(plan["apiPercentUsed"]),
                      percent(plan["totalPercentUsed"])]
        guard let total = fields[2].value else { return nil }
        // A reported percentage outside 0...100 is a schema change, not something to clamp
        // into range and present as real data (audit B-11).
        guard fields.allSatisfy({ field in
            guard case .value(let v) = field else { return true }
            return (0...100).contains(v)
        }) else { return nil }
        var windows = [UsageWindow(scope: nil, durationMinutes: duration,
                                   usedPercent: total, resetsAt: resets)]
        // autoPercentUsed/apiPercentUsed are the dashboard's Cursor Models/Other Models pools;
        // a bad or absent split only omits that window.
        if let auto = fields[0].value {
            windows.append(UsageWindow(scope: Self.cursorModelsScope, durationMinutes: duration,
                                       usedPercent: auto, resetsAt: resets))
        }
        if let api = fields[1].value {
            windows.append(UsageWindow(scope: Self.otherModelsScope, durationMinutes: duration,
                                       usedPercent: api, resetsAt: resets))
        }
        return windows
    }

    /// An int64 field, sent as a number or a string.
    static func int64(_ value: Any?) -> Int64? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return Int64(exactly: number.doubleValue)
        }
        return (value as? String).flatMap(Int64.init)
    }

    /// A percentage field: absent/null means not reported; a provided value must be a
    /// finite JSON number (bool excluded) or a finite Double-parsable numeric string.
    /// Anything else — bool, object, array, or a nonfinite value — is `.invalid`.
    enum PercentField: Equatable { case absent, value(Double), invalid

        var value: Double? {
            if case .value(let number) = self { return number }
            return nil
        }
    }

    /// True when the response reports a plan percentage outside 0...100.
    public static func hasOutOfRangePercent(usage: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: usage) as? [String: Any],
              let plan = object["planUsage"] as? [String: Any] else { return false }
        return [plan["autoPercentUsed"], plan["apiPercentUsed"], plan["totalPercentUsed"]].contains { raw in
            guard case .value(let v) = percent(raw) else { return false }
            return !(0...100).contains(v)
        }
    }

    static func percent(_ value: Any?) -> PercentField {
        guard let value, !(value is NSNull) else { return .absent }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            let double = number.doubleValue
            return double.isFinite ? .value(double) : .invalid
        }
        if let string = value as? String, let double = Double(string), double.isFinite {
            return .value(double)
        }
        return .invalid
    }

    static func clamped(_ value: Double) -> Double { min(100, max(0, value)) }
}

/// Reads Cursor usage through Cursor's dashboard API.
/// Off by default (`cursorUsageEnabled`): disabled means no Keychain read and no request at all.
/// The token is read per refresh, kept in memory for the request, and never stored or logged.
public struct CursorUsageCollector: Sendable {
    private let enabled: Bool
    private let runner: any UsageProcessRunner
    private let http: any UsageHTTP
    private let home: URL
    private let endpoint: URL
    private let now: @Sendable () -> Date
    /// Bounded read of `.cursor/auth.json` — the Keychain probe stays a bounded
    /// process call; this reader only bounds the file fallback.
    private let credentials: any UsageCredentialReading
    /// The `cursor-agent` binary when installed: a browser-session sign-in renews its stored
    /// Keychain token when the CLI runs, so an expired JWT gets one `status` call to renew it.
    private let cursorAgent: URL?
    private let renewalAttempts: CursorRenewalAttemptCache

    /// `endpoint` defaults to Cursor's fixed API host; tests inject their own.
    public init(enabled: Bool, runner: any UsageProcessRunner, http: any UsageHTTP,
                home: URL = FileManager.default.homeDirectoryForCurrentUser,
                endpoint: URL? = nil,
                now: @escaping @Sendable () -> Date = { Date() },
                credentials: any UsageCredentialReading = UsageFileCredentialReader(),
                cursorAgent: URL? = nil,
                renewalAttempts: CursorRenewalAttemptCache = CursorRenewalAttemptCache()) {
        self.enabled = enabled; self.runner = runner; self.http = http; self.home = home
        self.credentials = credentials
        self.cursorAgent = cursorAgent
        self.renewalAttempts = renewalAttempts
        self.endpoint = endpoint ?? URL(string: "https://api2.cursor.sh")!
        self.now = now
    }

    /// Row identifiers shared with the installed-but-disabled placeholder so a consent change
    /// keeps the same row identity.
    public static let rowID = "cursor:cursor"
    public static let rowAccountRef = "cursor"

    public func collect() -> [AccountUsage] {
        var mark: String?
        func finish(_ state: UsageState, _ windows: [UsageWindow] = []) -> AccountUsage {
            var row = AccountUsage(id: Self.rowID, provider: .cursor, accountRef: Self.rowAccountRef, label: "Cursor",
                                   plan: nil, windows: windows, state: state, readAt: now(), toolVersion: nil)
            row.signInMark = mark
            return row
        }
        guard enabled else { return [] }
        var token: String
        switch lookUpToken() {
        case .token(let found): token = found
        case .absent: return [finish(.unavailable(.noSignIn))]
        case .unreadable: return [finish(.failed(.credentialUnreadable))]
        }
        mark = UsageSignInMark.of(.cursor, token)
        // cursor-agent does not refresh its stored token on its own, but a browser
        // `cursor-agent login` session (about 60 days) renews it whenever the CLI runs —
        // ask once, then read the token again. API-key sign-ins (~1 hour) have no session
        // to renew and stay expired, so a token the CLI left expired is not asked about again.
        var renewalTimedOut = false
        if let expiry = UsageJSON.jwtExpiry(token), expiry <= now().addingTimeInterval(60),
           !renewalAttempts.contains(token), let renewal = renew() {
            switch renewal.token {
            case .unreadable: return [finish(.failed(.credentialUnreadable))]
            case .absent: break
            case .token(let renewed):
                token = renewed
                mark = UsageSignInMark.of(.cursor, renewed)
                renewalTimedOut = renewal.outcome == .timedOut
                // Only once it has really expired: the CLI may leave a token alone inside its
                // last minute, and that one still gets its try after it expires. And only when the
                // CLI ran to a clean end: offline or hung, it gave no verdict on this token.
                if renewal.outcome == .exited(0), let expiry = UsageJSON.jwtExpiry(renewed), expiry <= now() {
                    renewalAttempts.record(renewed)
                }
            }
        }
        if let expiry = UsageJSON.jwtExpiry(token), expiry <= now().addingTimeInterval(60) {
            // A renewal run that timed out (offline, or the CLI hung) gave no verdict: this is a
            // read that got no answer, not a sign-in known to have run out.
            return [finish(renewalTimedOut ? .failed(.timeout) : .unavailable(.signInExpired))]
        }
        let usageURL = endpoint.appendingPathComponent("aiserver.v1.DashboardService/GetCurrentPeriodUsage")
        guard let response = http.post(url: usageURL, bearer: token, timeout: 10) else {
            return [finish(.failed(.network))]
        }
        if let state = UsageHTTPStatus(response.status).state() { return [finish(state)] }
        guard let windows = CursorUsageParser.windows(usage: response.body) else {
            // A percentage outside 0...100 is a changed response, not "no usage" (audit B-11).
            return [finish(CursorUsageParser.hasOutOfRangePercent(usage: response.body)
                           ? .unavailable(.schemaChanged) : .notReporting)]
        }
        return [finish(.ok, windows)]
    }

    /// Runs `cursor-agent status` once so a live browser session can renew the stored
    /// Keychain token, then re-reads the token. Its output is discarded — only the
    /// side effect on the Keychain matters. nil when no agent is installed.
    private func renew() -> (token: TokenLookup, outcome: UsageProcessResult.Outcome)? {
        guard let cursorAgent, !Task.isCancelled else { return nil }
        let request = UsageProcessRequest(
            executable: cursorAgent,
            arguments: ["status"],
            environment: UsageChildEnvironment.make(for: cursorAgent, home: home),
            workingDirectory: FileManager.default.temporaryDirectory,
            maxOutputBytes: 8 * 1024,
            timeout: 8)
        let outcome = runner.run(request).outcome
        return Task.isCancelled ? nil : (lookUpToken(), outcome)
    }

    private enum TokenLookup {
        case token(String)
        case absent
        /// The Keychain didn't say whether there is a sign-in.
        case unreadable
    }

    /// The Cursor sign-in token: a bounded Keychain probe first, then — only when the Keychain has
    /// no such item — the bounded auth-file read. A present-but-invalid or overflowing Keychain
    /// answer is authoritative, and so is a lookup nobody answered: neither falls through to a
    /// different file's account.
    private func lookUpToken() -> TokenLookup {
        let request = UsageProcessRequest(
            executable: URL(fileURLWithPath: "/usr/bin/security"),
            arguments: ["find-generic-password", "-a", "cursor-user", "-s", "cursor-access-token", "-w"],
            environment: SystemClaudeAppControl.cleanEnvironment(from: ProcessInfo.processInfo.environment),
            workingDirectory: FileManager.default.temporaryDirectory,
            maxOutputBytes: 4098,
            timeout: KeychainItem.timeout)
        switch KeychainItem(runner.run(request)) {
        case .value(let raw): return UsageJSON.token(raw).map(TokenLookup.token) ?? .absent
        case .tooLong, .cancelled: return .absent
        case .unreadable: return .unreadable
        case .missing: break
        }
        guard !Task.isCancelled else { return .absent } // cancelled: no file fallback (audit B-11)
        let auth = home.appendingPathComponent(".cursor/auth.json")
        guard let data = credentials.read(auth),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = UsageJSON.token(object["accessToken"])
        else { return .absent }
        return .token(token)
    }
}

/// The expired token `cursor-agent status` left in place, kept as a SHA-256 in memory only —
/// never the token, never on disk. A sign-in with no session to renew (an API key) would
/// otherwise run cursor-agent on every refresh.
public final class CursorRenewalAttemptCache: @unchecked Sendable {
    private let lock = NSLock()
    private var unrenewed: Data?

    public init() {}

    func contains(_ token: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return unrenewed == Self.fingerprint(token)
    }

    func record(_ token: String) {
        lock.lock()
        unrenewed = Self.fingerprint(token)
        lock.unlock()
    }

    public func clear() {
        lock.lock()
        unrenewed = nil
        lock.unlock()
    }

    private static func fingerprint(_ token: String) -> Data {
        Data(SHA256.hash(data: Data(token.utf8)))
    }
}

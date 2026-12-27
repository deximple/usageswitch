import Foundation

/// OpenCode Go usage adapter: reads OpenCode 2's `opencode.db` `credential` table
/// (read-only) first, then falls back to OpenCode 1's `auth.json`, then sends one
/// read-only GET to `/zen/go/v1/usage`. Never writes credentials, never refreshes
/// OAuth tokens, and never mixes third-party provider accounts or cost totals.
public struct OpenCodeUsageCollector: Sendable {
    public static let rowID = "opencode:current"
    public static let rowAccountRef = "current"
    private static let endpoint = URL(string: "https://opencode.ai/zen/go/v1/usage")!
    private static let defaultConsoleServer = "https://opencode.ai/console"
    private static let allowedConsoleServers: Set<String> = [
        "https://opencode.ai/console",
        "https://console.opencode.ai",
    ]

    private let enabled: Bool
    private let http: any UsageHTTPTransport
    private let credentials: any UsageCredentialReading
    private let home: URL
    private let environment: [String: String]
    private let now: @Sendable () -> Date

    public init(enabled: Bool, http: any UsageHTTPTransport,
                credentials: any UsageCredentialReading,
                home: URL = FileManager.default.homeDirectoryForCurrentUser,
                environment: [String: String] = [:],
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.enabled = enabled; self.http = http; self.credentials = credentials
        self.home = home; self.environment = environment; self.now = now
    }

    private var dataDir: URL {
        // OPENCODE_DATA_DIR IS the data dir; XDG_DATA_HOME gets /opencode appended.
        if let o = environment["OPENCODE_DATA_DIR"], o.hasPrefix("/") {
            return URL(fileURLWithPath: o)
        }
        let root = environment["XDG_DATA_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil }
            ?? home.appendingPathComponent(".local/share").path
        return URL(fileURLWithPath: root).appendingPathComponent("opencode")
    }

    private var databaseFile: URL { dataDir.appendingPathComponent("opencode.db") }
    private var authFile: URL { dataDir.appendingPathComponent("auth.json") }

    private struct Credential {
        let token: String
        let workspace: String?
    }

    private enum CredentialLookup {
        case found(Credential)
        case expired(Credential)
        case none
        /// The database is there and did not open, or did not answer.
        case unreadable
        /// It answered, and keeps sign-ins in a way this build doesn't know.
        case changed
    }

    /// OpenCode 1's file is read when OpenCode 2's database holds no sign-in to use, and not when that
    /// database can't be read: it may hold another sign-in.
    private func lookupCredential() -> CredentialLookup {
        let dbResult = databaseCredential()
        switch dbResult {
        case .found, .unreadable, .changed: return dbResult
        case .expired, .none: return authFileCredential().map(CredentialLookup.found) ?? dbResult
        }
    }

    /// Reads OpenCode 2's `credential` table in strict read-only mode.
    /// Priority: active non-expired Console OAuth sign-in (`opencode`) with its
    /// workspace, then stored `opencode-go` key, then stored `opencode` key.
    private func databaseCredential() -> CredentialLookup {
        guard FileManager.default.fileExists(atPath: databaseFile.path) else { return .none }
        // Only a regular file, like every other sign-in file: a link is not followed.
        guard (try? databaseFile.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              let db = try? SQLiteDB(path: databaseFile.path, mode: .readOnly),
              let table = try? db.query("SELECT name FROM pragma_table_info('credential')")
        else { return .unreadable }
        let columns = Set(table.compactMap { $0[0].text })
        // No table, or the one only OpenCode 1.17.4 made: both still sign in to the file.
        if columns.isEmpty || (columns.contains("connector_id") && !columns.contains("integration_id")) { return .none }
        guard columns.isSuperset(of: ["id", "integration_id", "value", "active", "time_created"]) else { return .changed }

        guard let rows = try? db.query("""
            SELECT integration_id, value
            FROM credential
            WHERE integration_id IN ('opencode', 'opencode-go')
            ORDER BY COALESCE(active, 0) DESC, time_created DESC, id DESC
            LIMIT 64
            """) else {
            return .unreadable
        }

        let nowMs = now().timeIntervalSince1970 * 1000
        var bestOAuth: Credential?
        var bestGoKey: Credential?
        var bestSharedKey: Credential?
        var expiredOAuth: Credential?

        for row in rows {
            guard row.count >= 2,
                  let integration = row[0].text,
                  let rawValue = row[1].text,
                  let obj = UsageJSON.object(Data(rawValue.utf8)),
                  let type = obj["type"] as? String else { continue }

            let metadata = obj["metadata"] as? [String: Any]
            let server: String
            if let rawServer = metadata?["server"], !(rawServer is NSNull) {
                guard let s = rawServer as? String else { continue }
                server = s.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            } else {
                server = Self.defaultConsoleServer
            }
            guard Self.allowedConsoleServers.contains(server) else { continue }

            let workspace: String?
            if let rawOrg = metadata?["orgID"], !(rawOrg is NSNull) {
                guard let validOrg = UsageJSON.plainID(rawOrg) else { continue }
                workspace = validOrg
            } else {
                workspace = nil
            }

            if type == "oauth" && integration == "opencode" {
                guard let access = UsageJSON.token(obj["access"]) else { continue }
                if let rawExpires = obj["expires"], !(rawExpires is NSNull) {
                    guard let expires = UsageJSON.double(rawExpires), expires >= 0 else { continue }
                    if expires > 0 && expires <= nowMs {
                        if expiredOAuth == nil { expiredOAuth = Credential(token: access, workspace: workspace) }
                        continue
                    }
                }
                if bestOAuth == nil {
                    bestOAuth = Credential(token: access, workspace: workspace)
                }
            } else if type == "key" || type == "api" {
                guard let key = UsageJSON.token(obj["key"]) else { continue }
                let credential = Credential(token: key, workspace: workspace)
                if integration == "opencode-go" && bestGoKey == nil {
                    bestGoKey = credential
                } else if integration == "opencode" && bestSharedKey == nil {
                    bestSharedKey = credential
                }
            }
        }

        if let best = bestOAuth ?? bestGoKey ?? bestSharedKey {
            return .found(best)
        }
        return expiredOAuth.map(CredentialLookup.expired) ?? .none
    }

    /// OpenCode 1 fallback: `opencode-go`, then shared `opencode`, with `type: "api"`.
    private func authFileCredential() -> Credential? {
        guard let data = credentials.read(authFile),
              let object = UsageJSON.object(data) else { return nil }
        for entryKey in ["opencode-go", "opencode"] {
            if let entry = object[entryKey] as? [String: Any],
               entry["type"] as? String == "api",
               let key = UsageJSON.token(entry["key"]) {
                return Credential(token: key, workspace: nil)
            }
        }
        return nil
    }

    public func collect() -> [AccountUsage] {
        var signIn: Credential?
        func finish(_ state: UsageState, _ windows: [UsageWindow] = []) -> AccountUsage {
            var row = AccountUsage(id: Self.rowID, provider: .opencode, accountRef: Self.rowAccountRef,
                                   label: "OpenCode", plan: nil, windows: windows,
                                   state: state, readAt: now(), toolVersion: nil)
            row.signInMark = signIn.map { UsageSignInMark.of(.opencode, $0.token, $0.workspace ?? "") }
            return row
        }
        func success(_ windows: [UsageWindow]) -> AccountUsage {
            // a successful Go quota read is subscription billing, not API-key metering
            var row = finish(.ok, windows)
            row.plan = "Go"
            row.authentication = .subscription
            return row
        }
        guard enabled else { return [] }
        let credential: Credential
        switch lookupCredential() {
        case .found(let found): credential = found
        case .expired(let found):
            signIn = found
            return [finish(.unavailable(.signInExpired))]
        case .none: return [finish(.unavailable(.noSignIn))]
        case .unreadable: return [finish(.failed(.credentialUnreadable))]
        case .changed: return [finish(.unavailable(.schemaChanged))]
        }
        signIn = credential
        var headers = ["Authorization": "Bearer \(credential.token)", "Accept": "application/json"]
        if let workspace = credential.workspace {
            headers["x-opencode-org-id"] = workspace
        }
        let request = UsageHTTPRequest(url: Self.endpoint, method: .get,
            headers: headers, timeout: 10)
        guard let r = http.send(request) else { return [finish(.failed(.network))] }
        // 403: no Go plan — not confirmed logout.
        if let state = UsageHTTPStatus(r.status).state(forbidden: .notReporting) { return [finish(state)] }
        guard let root = UsageJSON.object(r.body),
              let usage = root["usage"] as? [String: Any] else {
            return [finish(.unavailable(.schemaChanged))]
        }
        var windows: [UsageWindow] = []
        for (scope, minutes) in [("rolling", 300), ("weekly", 10080), ("monthly", 43200)] {
            guard let raw = usage[scope] else { continue } // absent windows are fine
            guard let w = raw as? [String: Any],
                  let percent = UsageJSON.percent(w["percent"]) else {
                // a present window that won't parse is a schema break, not a drop
                return [finish(.unavailable(.schemaChanged))]
            }
            var reset: Date?
            if let rawReset = w["resetsAt"], !(rawReset is NSNull) {
                guard let parsed = UsageJSON.resetDateISO(rawReset) else {
                    return [finish(.unavailable(.schemaChanged))]
                }
                reset = parsed
            }
            let usedPercent = (w["status"] as? String == "rate-limited") ? 100 : percent
            windows.append(UsageWindow(scope: nil, durationMinutes: minutes,
                                       usedPercent: usedPercent, resetsAt: reset))
        }
        guard windows.isEmpty else { return [success(windows)] }
        // Usage listed under names this build doesn't know is a changed format, not "no usage"
        // (audit B2-U-01).
        return [finish(usage.isEmpty ? .notReporting : .unavailable(.schemaChanged))]
    }
}

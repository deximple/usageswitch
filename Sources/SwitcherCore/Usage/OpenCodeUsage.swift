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
        case expired
        case none
    }

    private func lookupCredential() -> CredentialLookup {
        let dbResult = databaseCredential()
        if case .found = dbResult { return dbResult }
        if let legacy = authFileCredential() { return .found(legacy) }
        return dbResult
    }

    /// Reads OpenCode 2's `credential` table in strict read-only mode.
    /// Priority: active non-expired Console OAuth sign-in (`opencode`) with its
    /// workspace, then stored `opencode-go` key, then stored `opencode` key.
    private func databaseCredential() -> CredentialLookup {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: databaseFile.path, isDirectory: &isDir),
              !isDir.boolValue,
              (try? databaseFile.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              let db = try? SQLiteDB(path: databaseFile.path, mode: .readOnly)
        else { return .none }

        guard let tableRows = try? db.query(
            "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'credential' LIMIT 1"
        ), !tableRows.isEmpty else {
            return .none
        }

        guard let rows = try? db.query("""
            SELECT integration_id, value
            FROM credential
            WHERE integration_id IN ('opencode', 'opencode-go')
            ORDER BY COALESCE(active, 0) DESC, time_created DESC, id DESC
            LIMIT 64
            """) else {
            return .none
        }

        let nowMs = now().timeIntervalSince1970 * 1000
        var bestOAuth: Credential?
        var bestGoKey: Credential?
        var bestSharedKey: Credential?
        var sawExpiredOAuth = false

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
                        sawExpiredOAuth = true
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
        return sawExpiredOAuth ? .expired : .none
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
        func finish(_ state: UsageState, _ windows: [UsageWindow] = []) -> AccountUsage {
            AccountUsage(id: Self.rowID, provider: .opencode, accountRef: Self.rowAccountRef,
                         label: "OpenCode", plan: nil, windows: windows,
                         state: state, readAt: now(), toolVersion: nil)
        }
        func success(_ windows: [UsageWindow]) -> AccountUsage {
            // a successful Go quota read is subscription billing, not API-key metering
            AccountUsage(id: Self.rowID, provider: .opencode, accountRef: Self.rowAccountRef,
                         label: "OpenCode", plan: "Go", windows: windows,
                         state: .ok, readAt: now(), toolVersion: nil,
                         authentication: .subscription)
        }
        guard enabled else { return [] }
        let credential: Credential
        switch lookupCredential() {
        case .found(let found): credential = found
        case .expired: return [finish(.unavailable(.signInExpired))]
        case .none: return [finish(.unavailable(.noSignIn))]
        }
        var headers = ["Authorization": "Bearer \(credential.token)", "Accept": "application/json"]
        if let workspace = credential.workspace {
            headers["x-opencode-org-id"] = workspace
        }
        let request = UsageHTTPRequest(url: Self.endpoint, method: .get,
            headers: headers, timeout: 10)
        guard let r = http.send(request) else { return [finish(.failed(.network))] }
        switch r.status {
        case 200: break
        case 401: return [finish(.failed(.signInRejected))]
        case 403: return [finish(.notReporting)] // no Go plan — not confirmed logout
        case 429: return [finish(.failed(.rateLimited))]
        default: return [finish(.failed(.network))]
        }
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

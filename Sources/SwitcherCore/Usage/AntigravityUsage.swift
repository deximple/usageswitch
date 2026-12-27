import Foundation

/// Antigravity reads quota through the official `agy usage --json` CLI (agy 1.5.22+),
/// falling back to the read-only `/usage` terminal screen on older `agy` binaries that
/// lack the `usage` subcommand. UsageSwitch never reads Antigravity Keychain tokens or
/// calls Google's quota API directly.
public struct AntigravityUsageCollector: Sendable {
    public static let rowID = "antigravity:current"
    public static let rowAccountRef = "current"

    private let enabled: Bool
    private let runner: any UsageProcessRunner
    private let screen: any AntigravityUsageScreenReading
    private let screenCache: AntigravityUsageScreenCache
    private let home: URL
    private let agy: URL?
    private let workingDirectory: URL
    private let now: @Sendable () -> Date

    public init(enabled: Bool,
                runner: any UsageProcessRunner = SystemUsageProcessRunner(),
                screen: any AntigravityUsageScreenReading = AntigravityUsageScreen(),
                screenCache: AntigravityUsageScreenCache = AntigravityUsageScreenCache(),
                home: URL = FileManager.default.homeDirectoryForCurrentUser,
                agy: URL? = nil,
                workingDirectory: URL = FileManager.default.temporaryDirectory,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.enabled = enabled
        self.runner = runner
        self.screen = screen
        self.screenCache = screenCache
        self.home = home
        self.agy = agy
        self.workingDirectory = workingDirectory
        self.now = now
    }

    public struct DiagnosticReading: Sendable {
        public let reading: AccountUsage
        public let stoppedAtTrustPrompt: Bool

        public init(reading: AccountUsage, stoppedAtTrustPrompt: Bool = false) {
            self.reading = reading
            self.stoppedAtTrustPrompt = stoppedAtTrustPrompt
        }
    }

    public func collect() -> [AccountUsage] {
        collectWithDiagnostic().map { [$0.reading] } ?? []
    }

    public func collectWithDiagnostic() -> DiagnosticReading? {
        func finish(_ state: UsageState, _ windows: [UsageWindow] = [],
                    readAt: Date? = nil, stoppedAtTrustPrompt: Bool = false) -> DiagnosticReading {
            DiagnosticReading(
                reading: AccountUsage(id: Self.rowID, provider: .antigravity, accountRef: Self.rowAccountRef,
                                      label: "Antigravity", plan: nil, windows: windows, state: state,
                                      readAt: readAt ?? now(), toolVersion: nil),
                stoppedAtTrustPrompt: stoppedAtTrustPrompt
            )
        }
        guard enabled else { return nil }
        guard let agy else { return finish(.unavailable(.cliMissing)) }
        guard !Task.isCancelled else { return finish(.failed(.refused)) }

        let env = AntigravityUsageCLI.environment(for: agy, home: home)
        let request = UsageProcessRequest(
            executable: agy,
            arguments: AntigravityUsageCLI.arguments,
            environment: env,
            workingDirectory: workingDirectory,
            timeout: 30,
            classifyStderr: AntigravityUsageCLI.classifyStderr
        )
        let result = runner.run(request)
        switch result.outcome {
        case .timedOut:
            return finish(.failed(.timeout))
        case .cancelled:
            return finish(.failed(.refused))
        case .failedToStart:
            return finish(UsageProcessResult.startFailure(of: agy))
        case .outputLimit:
            return finish(.unavailable(.schemaChanged))
        case .stopped, .exited(0):
            switch AntigravityUsageCLI.parse(result.lines) {
            case .windows(let windows):
                return finish(.ok, windows)
            case .state(let state):
                return finish(state)
            case .unrecognized:
                return finish(.unavailable(.schemaChanged))
            }
        case .exited:
            let parsed = AntigravityUsageCLI.parse(result.lines)
            if case .state(let state) = parsed, state != .unavailable(.schemaChanged) {
                return finish(state)
            }
            if let stderrState = result.stderrState {
                return finish(stderrState)
            }
            if case .state(let state) = parsed {
                return finish(state)
            }
            return probeOrFallback(agy: agy, environment: env, finish: finish)
        }
    }

    private func probeOrFallback(
        agy: URL,
        environment: [String: String],
        finish: (UsageState, [UsageWindow], Date?, Bool) -> DiagnosticReading
    ) -> DiagnosticReading {
        let help = runner.run(UsageProcessRequest(
            executable: agy,
            arguments: AntigravityUsageCLI.helpArguments,
            environment: environment,
            workingDirectory: workingDirectory,
            maxOutputBytes: 65_536,
            timeout: 10
        ))
        switch help.outcome {
        case .exited(0), .stopped:
            return finish(.failed(.refused), [], nil, false)
        case .timedOut:
            return finish(.failed(.timeout), [], nil, false)
        case .cancelled:
            return finish(.failed(.refused), [], nil, false)
        case .failedToStart:
            return finish(UsageProcessResult.startFailure(of: agy), [], nil, false)
        case .outputLimit, .exited:
            return readLegacyScreen(agy: agy, finish: finish)
        }
    }

    private func readLegacyScreen(
        agy: URL,
        finish: (UsageState, [UsageWindow], Date?, Bool) -> DiagnosticReading
    ) -> DiagnosticReading {
        guard !Task.isCancelled else { return finish(.failed(.refused), [], nil, false) }
        if let failure = screenCache.waiting(at: now()) { return finish(failure.state, [], failure.at, false) }
        let startedAt = now()
        let result = screen.read(executable: agy, now: startedAt)
        if result.state == .ok, !result.windows.isEmpty {
            screenCache.recordSuccess()
            return finish(.ok, result.windows, now(), false)
        }
        let failedAt = now()
        screenCache.recordFailure(result.state, at: failedAt)
        return finish(result.state, [], failedAt, result.stoppedAtTrustPrompt)
    }
}

/// Parsing and process configuration for `agy usage --json`.
public enum AntigravityUsageCLI {
    public static let arguments = ["usage", "--json"]
    public static let helpArguments = ["usage", "--help"]

    public enum ParseResult: Equatable, Sendable {
        case windows([UsageWindow])
        case state(UsageState)
        case unrecognized
    }

    public static func environment(for executable: URL, home: URL) -> [String: String] {
        var env = UsageChildEnvironment.make(for: executable, home: home)
        env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        env["BROWSER"] = "/usr/bin/false"
        return env
    }

    /// Parses stdout from `agy usage --json`. Accepts both the documented command envelope
    /// (`command.name == "usage"`, `command.data.groups`) and a direct `groups` object,
    /// with either snake_case or camelCase fields. Fails closed on unknown or invalid values.
    public static func parse(_ lines: [String]) -> ParseResult {
        let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty else { return .unrecognized }
        guard let object = jsonObject(from: joined) else { return .unrecognized }

        if let rawStatus = UsageJSON.string(object["status"]),
           rawStatus.caseInsensitiveCompare("SUCCESS") != .orderedSame {
            let text = [object["error"], object["message"], object["response"]]
                .compactMap { UsageJSON.string($0) }
                .joined(separator: " ")
            return .state(classifyErrorText(text) ?? .unavailable(.schemaChanged))
        }

        let groupsAny: [Any]
        if let command = object["command"] {
            guard let commandDict = command as? [String: Any],
                  let name = UsageJSON.string(commandDict["name"]),
                  name.caseInsensitiveCompare("usage") == .orderedSame,
                  let data = commandDict["data"] as? [String: Any],
                  let groups = data["groups"] as? [Any]
            else {
                return .state(.unavailable(.schemaChanged))
            }
            groupsAny = groups
        } else if let groups = object["groups"] as? [Any] {
            groupsAny = groups
        } else {
            return .state(.unavailable(.schemaChanged))
        }

        var windows: [UsageWindow] = []
        for entry in groupsAny {
            guard let group = entry as? [String: Any],
                  let rawScope = UsageJSON.string(group["name"] ?? group["displayName"]),
                  let buckets = group["buckets"] as? [Any]
            else {
                return .state(.unavailable(.schemaChanged))
            }
            let scope = AntigravityScope.canonical(rawScope)
            for rawBucket in buckets {
                guard let bucket = rawBucket as? [String: Any],
                      let remaining = remainingShare(bucket["remaining_fraction"] ?? bucket["remainingFraction"])
                else {
                    return .state(.unavailable(.schemaChanged))
                }
                let rawReset = bucket["reset_time"] ?? bucket["resetTime"]
                let resetsAt: Date?
                if let rawReset, !(rawReset is NSNull) {
                    guard let resetString = rawReset as? String else {
                        return .state(.unavailable(.schemaChanged))
                    }
                    let trimmed = resetString.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty {
                        resetsAt = nil
                    } else if let parsed = UsageJSON.resetDateISO(trimmed) {
                        resetsAt = parsed
                    } else {
                        return .state(.unavailable(.schemaChanged))
                    }
                } else {
                    resetsAt = nil
                }
                let duration = durationMinutes(for: UsageJSON.string(bucket["window"]))
                windows.append(UsageWindow(scope: scope, durationMinutes: duration,
                                           usedPercent: (1 - remaining) * 100,
                                           resetsAt: resetsAt))
            }
        }
        guard !windows.isEmpty else { return .state(.unavailable(.schemaChanged)) }
        return .windows(windows)
    }

    /// agy can report a little more than the whole of an untouched limit (1.0086 left was seen). Up to
    /// this much is the whole limit; anything further is another unit or a changed format.
    private static let largestShare = 1.1

    /// The share of a limit that is left, 0...1; nil for a value that can't be one.
    private static func remainingShare(_ value: Any?) -> Double? {
        UsageJSON.percent(value, in: 0...largestShare).map { min($0, 1) }
    }

    /// Classifies `agy usage --json` stderr into a safe UsageState without retaining text.
    /// Returns nil for unrecognized messages or unsupported subcommand/flag errors so the
    /// collector can probe `agy usage --help` for legacy fallback.
    public static func classifyStderr(_ text: String) -> UsageState? {
        let lower = text.lowercased()
        let unsupported = ["unexpected argument", "unknown command", "unknown flag",
                           "unrecognized", "invalid option"]
        if unsupported.contains(where: { lower.contains($0) }) { return nil }
        return classifyErrorText(lower)
    }

    private static func classifyErrorText(_ text: String) -> UsageState? {
        let lower = text.lowercased()
        guard !lower.isEmpty else { return nil }
        if lower.contains("api key") || lower.contains("api-key")
            || lower.contains("quota is not available") || lower.contains("not available for api") {
            return .notReporting
        }
        if lower.contains("token expired") || lower.contains("session expired")
            || lower.contains("credentials expired") || lower.contains("re-authenticate") {
            return .unavailable(.signInExpired)
        }
        if lower.contains("please sign in") || lower.contains("not signed in")
            || lower.contains("not logged in") || lower.contains("sign in to view")
            || lower.contains("login required") || lower.contains("unauthenticated")
            || lower.contains("authentication required") {
            return .unavailable(.noSignIn)
        }
        if lower.contains("rate limit") || lower.contains("too many requests") || lower.contains("429") {
            return .failed(.rateLimited)
        }
        if lower.contains("no such host") || lower.contains("connection refused")
            || lower.contains("network is unreachable") || lower.contains("offline")
            || lower.contains("dial tcp") || lower.contains("timed out") {
            return .failed(.network)
        }
        return nil
    }

    private static func jsonObject(from text: String) -> [String: Any]? {
        if let direct = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] {
            return direct
        }
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"),
              start < end
        else { return nil }
        let slice = String(text[start...end])
        guard let parsed = try? JSONSerialization.jsonObject(with: Data(slice.utf8)) as? [String: Any],
              parsed["command"] != nil || parsed["groups"] != nil || parsed["status"] != nil
        else { return nil }
        return parsed
    }

    private static func durationMinutes(for window: String?) -> Int? {
        switch window?.lowercased() {
        case "weekly": return 10_080
        case "5h": return 300
        default: return nil
        }
    }
}

/// One spelling for quota-group names, used by the CLI JSON and legacy screen paths so pins and
/// alerts key the same window identically (audit B-09). The screen path's words-capitalized
/// spelling is the reference, so existing pins stay valid.
public enum AntigravityScope {
    /// Lowercases, then capitalizes the first letter of each word: "GEMINI MODELS" and
    /// "gemini models" both become "Gemini Models".
    public static func canonical(_ scope: String) -> String {
        scope.lowercased()
            .split(separator: " ", omittingEmptySubsequences: true)
            .map { word in
                var scalars = String(word)
                scalars.replaceSubrange(...scalars.startIndex,
                                        with: scalars.prefix(1).uppercased())
                return scalars
            }
            .joined(separator: " ")
    }

    /// A stored row key (`antigravity:current/<kind>/<scope>`) with its scope in the canonical
    /// spelling. Pins and warnings saved under different casings ("Claude and GPT models") keep
    /// matching. Keys of other rows are returned unchanged.
    public static func canonicalKey(_ key: String) -> String {
        let prefix = AntigravityUsageCollector.rowID + "/"
        guard key.hasPrefix(prefix) else { return key }
        let rest = key.dropFirst(prefix.count)
        guard let slash = rest.firstIndex(of: "/") else { return key }
        let scope = rest[rest.index(after: slash)...]
        guard !scope.isEmpty else { return key }
        return prefix + String(rest[...slash]) + canonical(String(scope))
    }
}

/// Failure backoff for the legacy `/usage` terminal fallback. Never caches `.ok` windows
/// across refreshes, because without a credential check the app cannot prove the signed-in
/// account did not change between reads.
public final class AntigravityUsageScreenCache: @unchecked Sendable {
    static let minimumInterval: TimeInterval = 9 * 60
    private let lock = NSLock()
    private var lastFailure: Failure?

    public init() {}

    struct Failure: Equatable {
        let state: UsageState
        let at: Date
    }

    /// The last failed read while the screen is left alone, to be reported as it was: when, and why. nil when
    /// the screen may be read.
    func waiting(at now: Date) -> Failure? {
        lock.lock()
        defer { lock.unlock() }
        return lastFailure.flatMap { (0..<Self.minimumInterval).contains(now.timeIntervalSince($0.at)) ? $0 : nil }
    }

    func recordSuccess() {
        lock.lock()
        lastFailure = nil
        lock.unlock()
    }

    func recordFailure(_ state: UsageState, at date: Date) {
        lock.lock()
        lastFailure = Failure(state: state, at: date)
        lock.unlock()
    }

    public func clear() {
        lock.lock()
        lastFailure = nil
        lock.unlock()
    }
}

import Foundation

/// Reads the default `claude` CLI sign-in's usage by running `claude -p /usage`. The CLI self-updates
/// into `~/.local/share/claude/versions/`, so the binary and its version are rediscovered on every read.
/// The vendor binary uses its own sign-in; UsageSwitch only sees what it answers.
public struct ClaudeUsageCollector: Sendable {
    /// The fixed invocation: no project settings, no MCP config, no hooks, no session persistence.
    public static let arguments = [
        "-p", "--setting-sources", "local", "--strict-mcp-config", "--no-session-persistence",
        "--settings", #"{"disableAllHooks":true,"disableClaudeAiConnectors":true}"#,
        "/usage", "--output-format", "stream-json", "--verbose",
    ]

    private let runner: any UsageProcessRunner
    private let home: URL
    private let managed: ClaudeManagedSettings
    private let binaryPaths: [URL]
    private let workingDirectory: URL
    private let now: @Sendable () -> Date
    private let served: ClaudeServedLimits?

    /// `home` is the real home by default; tests pass a temp home. `binaryPaths` overrides the
    /// discovery list (home-relative candidates plus the two system locations). `workingDirectory`
    /// must already exist; the collector never creates or removes it. `served` is kept from one read
    /// to the next, so that an answer the CLI repeats is not taken for a new one; nil doesn't ask.
    public init(runner: any UsageProcessRunner,
                home: URL = FileManager.default.homeDirectoryForCurrentUser,
                managed: ClaudeManagedSettings = .system,
                binaryPaths: [URL]? = nil,
                workingDirectory: URL,
                now: @escaping @Sendable () -> Date = { Date() },
                served: ClaudeServedLimits? = nil) {
        self.runner = runner
        self.home = home
        self.managed = managed
        self.binaryPaths = binaryPaths ?? Self.defaultBinaryPaths(home: home)
        self.workingDirectory = workingDirectory
        self.now = now
        self.served = served
    }

    static func defaultBinaryPaths(home: URL) -> [URL] {
        [
            home.appendingPathComponent(".local/bin/claude"),
            home.appendingPathComponent(".claude/local/claude"),
            URL(fileURLWithPath: "/opt/homebrew/bin/claude"),
            URL(fileURLWithPath: "/usr/local/bin/claude"),
        ]
    }

    private func finish(_ state: UsageState, _ windows: [UsageWindow] = [],
                        toolVersion: String? = nil) -> AccountUsage {
        AccountUsage(id: "claude:cli", provider: .claude, accountRef: "cli", label: "CLI sign-in",
                     plan: nil, windows: windows, state: state, readAt: now(), toolVersion: toolVersion)
    }

    public func collect() -> AccountUsage {
        guard let binary = binaryPaths.first(where: { UsageInstallations.isTrustworthyExecutable($0) })
        else { return finish(.unavailable(.cliMissing)) }
        let toolVersion = Self.toolVersion(of: binary)
        guard !managed.shuts(claudeFolder: home.appendingPathComponent(".claude", isDirectory: true))
        else { return finish(.unavailable(.managed), toolVersion: toolVersion) }
        let environment = Self.environment(for: binary, home: home)
        let read = Self.readUsage(runner: runner, binary: binary, environment: environment,
                                  workingDirectory: workingDirectory, timeout: 60, now: now)
        if read.state == .notReporting,
           ClaudeProfileUsageCollector.defaultSignInStatus(
               runner: runner, binary: binary, environment: environment,
               workingDirectory: workingDirectory) == .signedOut {
            return finish(.unavailable(.noSignIn), toolVersion: toolVersion)
        }
        return finish(read, toolVersion: toolVersion, login: nil)
    }

    /// The row for one run of `/usage`, whose sign-in the CLI said is `login`'s (`mark`).
    private func finish(_ read: Read, toolVersion: String?, login: String?) -> AccountUsage {
        let read = served?.settled(read, row: "claude:cli", toolVersion: toolVersion, login: login, now: now()) ?? read
        return finish(read.state, read.windows, toolVersion: toolVersion)
    }

    /// The default CLI's reading, saying which of the saved `accounts` the CLI is signed in as when
    /// it is one of them (`ClaudeDefaultCLI`). The CLI is asked who it is before its limits are
    /// read and — when that answer was a saved account — again after, so a sign-in that changed
    /// in between is no one's. With no saved account it is not asked unless `/usage` reports no
    /// limits (to tell a signed-out CLI from an account with no subscription limits).
    public func collect(among accounts: [ClaudeDefaultCLI.Account]) -> AccountUsage {
        guard !accounts.isEmpty else { return collect() }
        guard let binary = binaryPaths.first(where: { UsageInstallations.isTrustworthyExecutable($0) })
        else { return finish(.unavailable(.cliMissing)) }
        let toolVersion = Self.toolVersion(of: binary)
        guard !managed.shuts(claudeFolder: home.appendingPathComponent(".claude", isDirectory: true))
        else { return finish(.unavailable(.managed), toolVersion: toolVersion) }
        let environment = Self.environment(for: binary, home: home)
        let beforeStatus = ClaudeProfileUsageCollector.defaultSignInStatus(
            runner: runner, binary: binary, environment: environment, workingDirectory: workingDirectory)
        if beforeStatus == .signedOut {
            return finish(.unavailable(.noSignIn), toolVersion: toolVersion)
        }
        let read = Self.readUsage(runner: runner, binary: binary, environment: environment,
                                  workingDirectory: workingDirectory, timeout: 60, now: now)
        func row(of person: String?) -> AccountUsage {
            var usage = finish(read, toolVersion: toolVersion, login: person)
            usage.signInMark = person
            return usage
        }
        // The person, whether saved or not: an account that is saved in the app, or deleted from it, between
        // two reads is still the same sign-in, and someone who is not saved is still not another one's.
        let person = Self.mark(beforeStatus)
        guard case .signedIn(let before) = beforeStatus,
              let account = ClaudeDefaultCLI.accountID(of: before, among: accounts) else { return row(of: person) }
        let afterStatus = ClaudeProfileUsageCollector.defaultSignInStatus(
            runner: runner, binary: binary, environment: environment, workingDirectory: workingDirectory)
        if case .signedIn(let after) = afterStatus,
           ClaudeDefaultCLI.accountID(before: before, after: after, among: accounts) == nil {
            // Signed in as another by then: good numbers may be of either, and a failed read is of the later.
            var usage = row(of: nil)
            if usage.state != .ok { usage.signInMark = Self.mark(afterStatus) }
            return usage
        }
        let usage = row(of: person)
        // Signed out, the CLI leaves the limits out too.
        if usage.state != .ok, afterStatus == .signedOut {
            return finish(.unavailable(.noSignIn), toolVersion: toolVersion)
        }
        guard case .signedIn = afterStatus else { return usage }
        return usage.confirmedDefaultCLI(of: account)
    }

    /// The person the CLI named, as `UsageSignInMark` keeps one; nil when it named no one.
    private static func mark(_ status: ClaudeProfileUsageCollector.DefaultSignInStatus) -> String? {
        guard case .signedIn(let login?) = status else { return nil }
        return UsageSignInMark.of(.claude, login.orgID, login.email.lowercased())
    }

    /// Who the default sign-in is, as the CLI itself reports it (`claude auth status --json`): its
    /// organization ID and email, to tell which saved account it is (`ClaudeDefaultCLI`). Nothing
    /// of the sign-in is read from disk, and the answer is kept nowhere. nil when the CLI is
    /// signed out, is not run here (no binary, managed settings), or its answer is not understood.
    public func signedInLogin() -> ClaudeDefaultCLI.Login? {
        guard let binary = binaryPaths.first(where: { UsageInstallations.isTrustworthyExecutable($0) }),
              !managed.shuts(claudeFolder: home.appendingPathComponent(".claude", isDirectory: true))
        else { return nil }
        return ClaudeProfileUsageCollector.signedInLogin(
            runner: runner, binary: binary, environment: Self.environment(for: binary, home: home),
            workingDirectory: workingDirectory)
    }

    /// What one run of `/usage` came back with.
    typealias Read = (state: UsageState, windows: [UsageWindow], delivery: ClaudeUsageLimits.Delivery)

    static func readUsage(runner: any UsageProcessRunner, binary: URL,
                          environment: [String: String], workingDirectory: URL, timeout: TimeInterval,
                          now: @Sendable () -> Date) -> Read {
        guard isDirectory(workingDirectory) else { return (.failed(.refused), [], .noReport) }
        let request = UsageProcessRequest(executable: binary, arguments: Self.arguments,
            environment: environment, workingDirectory: workingDirectory,
            stopWhen: { ClaudeUsageOutput.stops($0) || ClaudeUsageOutput.answers($0) },
            timeout: timeout)
        let result = runner.run(request)
        switch result.outcome {
        case .timedOut: return (.failed(.timeout), [], .noReport)
        case .failedToStart: return (UsageProcessResult.startFailure(of: binary), [], .noReport)
        case .outputLimit: return (.unavailable(.refused), [], .noReport)
        case .cancelled: return (.unavailable(.refused), [], .noReport)
        case .stopped, .exited:
            switch ClaudeUsageOutput.text(in: result.lines) {
            case .failure:
                return (.unavailable(.refused), [], .noReport)
            case .success(let text):
                let read = windows(panel: text, limits: ClaudeUsageLimits.reading(in: result.lines), readAt: now())
                return (read.state, read.windows, ClaudeUsageLimits.delivery(in: result.lines))
            }
        }
    }

    /// The reading out of an accepted answer. The panel says which limits there are; the
    /// structured rows give their numbers, whose resets are exact. The rows stand alone only when
    /// the panel prints no limit at all and every row is of a kind this build knows, so a limit
    /// is never dropped. An older CLI sends the panel only.
    static func windows(panel text: String, limits: ClaudeUsageLimits.Reading,
                        readAt: Date) -> (state: UsageState, windows: [UsageWindow]) {
        switch ClaudeUsageText.windows(text, readAt: readAt) {
        case .success(let panel):
            guard case .windows(let rows, _) = limits else { return (.ok, panel) }
            return (.ok, ClaudeUsageLimits.refining(panel, with: rows))
        case .failure(.notReporting):
            switch limits {
            case .absent: return (.notReporting, [])
            case .windows(let rows, complete: true): return (.ok, rows)
            // Limits this build can't read are a changed format, not an account that reports none.
            case .windows, .unreadable: return (.unavailable(.schemaChanged), [])
            }
        case .failure(.unreadable):
            return (.unavailable(.schemaChanged), [])
        }
    }

    static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// The version in the binary's resolved path (`…/versions/<v>`), else nil.
    static func toolVersion(of binary: URL) -> String? {
        let resolved = binary.resolvingSymlinksInPath()
        return resolved.deletingLastPathComponent().lastPathComponent == "versions"
            ? resolved.lastPathComponent : nil
    }

    /// The Dock-like environment minus CLAUDE_CONFIG_DIR (the default sign-in lives in ~/.claude),
    /// plus the flags that keep the run quiet and local — with a PATH that can find a script
    /// launcher's interpreter (audit B-05).
    static func environment(for binary: URL, home: URL) -> [String: String] {
        var environment = UsageChildEnvironment.make(for: binary, home: home)
        environment["CLAUDE_CONFIG_DIR"] = nil
        environment["DISABLE_AUTOUPDATER"] = "1"
        environment["ENABLE_CLAUDEAI_MCP_SERVERS"] = "false"
        environment["CLAUDE_CODE_AUTO_CONNECT_IDE"] = "0"
        environment["CLAUDE_CODE_IDE_SKIP_AUTO_INSTALL"] = "1"
        return environment
    }
}

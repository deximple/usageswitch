import Darwin
import Foundation

public struct ClaudeProfileUsageCollector: Sendable {
    private struct AuthStatus: Equatable {
        let loggedIn: Bool
        let authMethod: String?
        let apiProvider: String?
        let analyticsDisabled: Bool
        let projectsDirectory: String?
        let configDirectory: String?
        let email: String?
        let orgId: String?
        let orgName: String?
        let subscriptionType: String?
    }

    private enum AuthResult {
        case status(AuthStatus)
        case problem(UsageState)
    }

    private enum AuthValidation {
        case valid
        case problem(UsageState)
    }

    private let binding: ClaudeProfileBinding
    /// The saved account's email; compared against the CLI sign-in's email when both are
    /// known, case-insensitively (audit B-11).
    private let expectedEmail: String?
    private let runner: any UsageProcessRunner
    private let home: URL
    private let managed: ClaudeManagedSettings
    private let binaryPaths: [URL]
    private let excludedRoots: [URL]
    private let workingDirectory: URL
    private let now: @Sendable () -> Date
    private let served: ClaudeServedLimits?

    public init(binding: ClaudeProfileBinding, runner: any UsageProcessRunner,
                expectedEmail: String? = nil,
                home: URL = FileManager.default.homeDirectoryForCurrentUser,
                managed: ClaudeManagedSettings = .system,
                binaryPaths: [URL]? = nil,
                excludedRoots: [URL],
                workingDirectory: URL,
                now: @escaping @Sendable () -> Date = { Date() },
                served: ClaudeServedLimits? = nil) {
        self.binding = binding
        self.expectedEmail = expectedEmail
        self.runner = runner
        self.home = home
        self.managed = managed
        self.binaryPaths = binaryPaths ?? ClaudeUsageCollector.defaultBinaryPaths(home: home)
        self.excludedRoots = excludedRoots
        self.workingDirectory = workingDirectory
        self.now = now
        self.served = served
    }

    public func collect() -> AccountUsage? {
        func finish(_ state: UsageState, _ windows: [UsageWindow] = [],
                    toolVersion: String? = nil) -> AccountUsage {
            AccountUsage(id: "claude:app:\(binding.accountId)", provider: .claude,
                         accountRef: "app:\(binding.accountId)", label: "Claude profile",
                         plan: nil, windows: windows, state: state, readAt: now(),
                         toolVersion: toolVersion, authentication: .unknown, identityKey: nil)
        }

        guard !Task.isCancelled else { return nil }
        guard let binary = binaryPaths.first(where: { UsageInstallations.isTrustworthyExecutable($0) })
        else { return finish(.unavailable(.cliMissing)) }
        guard !Task.isCancelled else { return nil }
        let toolVersion = ClaudeUsageCollector.toolVersion(of: binary)
        guard !Task.isCancelled else { return nil }
        guard let profile = ClaudeProfileDirectory.validate(
            path: binding.profilePath, home: home, excludedRoots: excludedRoots),
              profile.path == binding.profilePath,
              let initialFileIdentity = ClaudeProfileDirectory.identity(at: profile)
        else { return finish(.unavailable(.profileInvalid), toolVersion: toolVersion) }
        guard !Task.isCancelled else { return nil }
        guard !managed.shuts(claudeFolder: profile)
        else { return finish(.unavailable(.managed), toolVersion: toolVersion) }
        guard !Task.isCancelled else { return nil }

        let problemA = Self.identityProblem(profile: profile, binding: binding)
        guard !Task.isCancelled else { return nil }
        if let problemA { return finish(problemA, toolVersion: toolVersion) }

        var environment = ClaudeUsageCollector.environment(for: binary, home: home)
        environment["CLAUDE_CONFIG_DIR"] = profile.path
        let authResultA = Self.authStatus(runner: runner, binary: binary, environment: environment,
                                          workingDirectory: workingDirectory)
        guard !Task.isCancelled else { return nil }
        let authA: AuthStatus
        switch authResultA {
        case .status(let status): authA = status
        case .problem(let state): return finish(state, toolVersion: toolVersion)
        }
        switch Self.validate(auth: authA, binding: binding, profile: profile, expectedEmail: expectedEmail) {
        case .valid: break
        case .problem(let state): return finish(state, toolVersion: toolVersion)
        }
        guard !Task.isCancelled else { return nil }

        let parsed = ClaudeUsageCollector.readUsage(runner: runner, binary: binary,
            environment: environment, workingDirectory: workingDirectory, timeout: 60, now: now)
        guard !Task.isCancelled else { return nil }

        // Whose usage that was, asked again. A profile that is gone, signed out or half written by now
        // names nobody else, and says what it would have said before the read.
        guard ClaudeProfileDirectory.validate(path: binding.profilePath, home: home,
                                             excludedRoots: excludedRoots) == profile
        else { return finish(.unavailable(.profileInvalid), toolVersion: toolVersion) }
        guard ClaudeProfileDirectory.identity(at: profile) == initialFileIdentity
        else { return finish(.failed(.accountMismatch), toolVersion: toolVersion) }
        guard !Task.isCancelled else { return nil }
        let problemB = Self.identityProblem(profile: profile, binding: binding)
        guard !Task.isCancelled else { return nil }
        if let problemB { return finish(problemB, toolVersion: toolVersion) }
        let authResultB = Self.authStatus(runner: runner, binary: binary, environment: environment,
                                          workingDirectory: workingDirectory)
        guard !Task.isCancelled else { return nil }
        let authB: AuthStatus
        switch authResultB {
        case .status(let status): authB = status
        case .problem(let state): return finish(state, toolVersion: toolVersion)
        }
        if case .problem(let state) = Self.validate(auth: authB, binding: binding, profile: profile, expectedEmail: expectedEmail) {
            return finish(state, toolVersion: toolVersion)
        }
        guard authB == authA else { return finish(.failed(.accountMismatch), toolVersion: toolVersion) }
        guard !Task.isCancelled else { return nil }

        let read = served?.settled(parsed, row: "claude:app:\(binding.accountId)", toolVersion: toolVersion,
                                   login: binding.accountId, now: now()) ?? parsed
        return finish(read.state, read.windows, toolVersion: toolVersion)
    }

    private static func validate(auth: AuthStatus, binding: ClaudeProfileBinding,
                                 profile: URL, expectedEmail: String?) -> AuthValidation {
        guard auth.loggedIn else { return .problem(.unavailable(.noSignIn)) }
        guard auth.orgId == binding.orgUuid else { return .problem(.failed(.accountMismatch)) }
        if let expectedEmail, !expectedEmail.isEmpty, let email = auth.email,
           email.caseInsensitiveCompare(expectedEmail) != .orderedSame {
            // The CLI is signed in as a different account — never trust its quota (B-11).
            return .problem(.failed(.accountMismatch))
        }
        guard let configDirectory = auth.configDirectory,
              ClaudeProfileDirectory.realpathValue(configDirectory) == profile.path
        else { return .problem(.unavailable(.profileInvalid)) }
        return .valid
    }

    /// What the profile's `.claude.json` says against reading it as this account's; nil when it names the
    /// account. A file that can't be read just now, or is half written, is unread — not a changed format.
    private static func identityProblem(profile: URL, binding: ClaudeProfileBinding) -> UsageState? {
        let path = profile.appendingPathComponent(".claude.json").path
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { return .failed(.credentialUnreadable) }
        defer { close(descriptor) }
        var attributes = stat()
        guard fstat(descriptor, &attributes) == 0, (attributes.st_mode & S_IFMT) == S_IFREG
        else { return .failed(.credentialUnreadable) }
        guard (0...4 * 1_048_576).contains(attributes.st_size) else { return .failed(.schemaChanged) }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = buffer.withUnsafeMutableBytes { bytes in
                read(descriptor, bytes.baseAddress, bytes.count)
            }
            guard count >= 0 else { return .failed(.credentialUnreadable) }
            if count == 0 { break }
            guard data.count <= 4 * 1_048_576 - count else { return .failed(.schemaChanged) }
            data.append(contentsOf: buffer.prefix(count))
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return .failed(.credentialUnreadable) }
        guard let account = object["oauthAccount"] as? [String: Any] else { return .unavailable(.noSignIn) }
        guard let accountUuid = account["accountUuid"] as? String,
              let orgUuid = account["organizationUuid"] as? String,
              !accountUuid.isEmpty, !orgUuid.isEmpty
        else { return .failed(.schemaChanged) }
        return accountUuid == binding.accountUuid && orgUuid == binding.orgUuid ? nil : .failed(.accountMismatch)
    }

    private static func authStatus(runner: any UsageProcessRunner, binary: URL,
                                   environment: [String: String], workingDirectory: URL) -> AuthResult {
        guard ClaudeUsageCollector.isDirectory(workingDirectory) else { return .problem(.failed(.refused)) }
        let result = runner.run(UsageProcessRequest(executable: binary,
            arguments: authStatusArguments, environment: environment,
            workingDirectory: workingDirectory, timeout: 20))
        switch result.outcome {
        case .timedOut: return .problem(.failed(.timeout))
        case .failedToStart: return .problem(UsageProcessResult.startFailure(of: binary))
        case .outputLimit: return .problem(.unavailable(.refused))
        case .cancelled: return .problem(.unavailable(.refused))
        case .stopped, .exited: break
        }
        guard let value = try? JSONSerialization.jsonObject(
            with: Data(result.lines.joined(separator: "\n").utf8)) as? [String: Any],
              let status = parseAuthStatus(value)
        else { return .problem(.failed(.schemaChanged)) }
        return .status(status)
    }

    /// What `claude auth status --json` says for the default sign-in: signed in (with org/email
    /// when both are present), explicitly signed out, or unknown (command failed or unreadable).
    enum DefaultSignInStatus: Equatable {
        case signedIn(ClaudeDefaultCLI.Login?)
        case signedOut
        case unknown
    }

    static func defaultSignInStatus(runner: any UsageProcessRunner, binary: URL,
                                    environment: [String: String],
                                    workingDirectory: URL) -> DefaultSignInStatus {
        guard case .status(let status) = authStatus(runner: runner, binary: binary, environment: environment,
                                                    workingDirectory: workingDirectory)
        else { return .unknown }
        guard status.loggedIn else { return .signedOut }
        guard let orgID = status.orgId, let email = status.email,
              !orgID.isEmpty, !email.isEmpty
        else { return .signedIn(nil) }
        return .signedIn(ClaudeDefaultCLI.Login(orgID: orgID, email: email))
    }

    /// The organization ID and email of a signed-in status, read with the same command and the
    /// same parser for the default sign-in (`ClaudeUsageCollector.signedInLogin`).
    static func signedInLogin(runner: any UsageProcessRunner, binary: URL,
                              environment: [String: String], workingDirectory: URL) -> ClaudeDefaultCLI.Login? {
        guard case .signedIn(let login) = defaultSignInStatus(
            runner: runner, binary: binary, environment: environment, workingDirectory: workingDirectory)
        else { return nil }
        return login
    }

    /// The sign-in status command this collector runs.
    public static let authStatusArguments = ["auth", "status", "--json"]

    /// Whether that command's output still has the shape this build reads. Shape only, for
    /// the vendor drift check (scripts/vendor-drift.sh): no value is kept.
    public static func understandsAuthStatus(_ output: Data) -> Bool {
        (try? JSONSerialization.jsonObject(with: output) as? [String: Any]).flatMap(parseAuthStatus) != nil
    }

    private static func parseAuthStatus(_ value: [String: Any]) -> AuthStatus? {
        func optionalString(_ key: String) -> String? {
            guard let value = value[key] else { return nil }
            if value is NSNull { return nil }
            return value as? String
        }
        guard let loggedIn = value["loggedIn"] as? Bool else { return nil }
        func hasValidOptionalString(_ key: String) -> Bool {
            // Signed out, CLI 2.1.323 omits the identity keys instead of sending null; a
            // signed-in status must still carry every key.
            guard let value = value[key] else { return !loggedIn }
            return value is NSNull || value is String
        }
        guard ["authMethod", "apiProvider", "projectsDirectory", "configDirectory",
               "email", "orgId", "orgName", "subscriptionType"].allSatisfy(hasValidOptionalString),
              let analyticsDisabled = value["analyticsDisabled"] as? Bool
        else { return nil }
        return AuthStatus(loggedIn: loggedIn,
            authMethod: optionalString("authMethod"), apiProvider: optionalString("apiProvider"),
            analyticsDisabled: analyticsDisabled,
            projectsDirectory: optionalString("projectsDirectory"),
            configDirectory: optionalString("configDirectory"), email: optionalString("email"),
            orgId: optionalString("orgId"), orgName: optionalString("orgName"),
            subscriptionType: optionalString("subscriptionType"))
    }
}

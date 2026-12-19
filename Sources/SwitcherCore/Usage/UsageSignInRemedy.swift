import Foundation

/// A reading that will not come back until the user signs in again with the tool's own command.
/// The details show it as a step to take — the fact, what to do, the command — where a sentence
/// would have to be read and the command retyped. The step's button runs the command in Terminal
/// (`SignInScript`); the sign-in itself is the user's, in the tool's own flow.
public struct UsageSignInRemedy: Equatable, Sendable {
    /// The fact, in the words the list uses for this reading.
    public let title: String
    public let instruction: String
    /// The command as it is typed in Terminal.
    public let command: String
    /// Something to know while signing in, where the tool has it; nil for most.
    public let note: String?
    /// The tool the command belongs to, and the profile it signs in when it is a Claude profile's.
    let provider: UsageProvider
    let profilePath: String?

    /// The step for a reading whose sign-in ran out, was refused by the service, or (for the
    /// default Claude CLI) is signed out. Nil for every other state — nothing else is fixed by
    /// signing in — and nil for an account that lives in a home or a profile of its own, which
    /// the bare command would not sign in: a Codex account is signed in from the Codex tab, a
    /// Claude profile with `claudeProfile(path:)`.
    public static func of(_ usage: AccountUsage) -> UsageSignInRemedy? {
        guard usage.provider != .codex, !usage.pinsAccountIdentity else { return nil }
        let title: L10nKey
        let body: L10nKey
        switch usage.state {
        case .unavailable(.signInExpired), .failed(.signInExpired):
            title = .usageRemedySignInExpired
            body = .usageRemedySignInBody
        case .unavailable(.signInRejected), .failed(.signInRejected):
            title = .usageRemedySignInRejected
            body = .usageRemedySignInBody
        case .unavailable(.noSignIn) where usage.provider == .claude:
            title = .usageRemedyNoSignIn
            body = .usageRemedyNoSignInBody
        default: return nil
        }
        // Cursor signs in two ways, and the one made with an API key runs out in about an hour:
        // said here, where the choice is made, it keeps the step from coming back every hour.
        let note = usage.provider == .cursor ? L10n.t(.usageRemedyCursorBrowser) : nil
        // The default Claude CLI reading strips CLAUDE_CONFIG_DIR so it always checks ~/.claude;
        // unset it here too so a shell profile exporting another profile still signs in ~/.claude.
        // The displayed/copied command uses `env -u` (works in zsh, bash, and fish; `claude` has no `=`).
        let base = UsageText.cliCommand(usage.provider)
        let command = usage.provider == .claude ? "env -u CLAUDE_CONFIG_DIR \(base)" : base
        return UsageSignInRemedy(title: L10n.t(title), instruction: L10n.t(body),
                                 command: command, note: note,
                                 provider: usage.provider, profilePath: nil)
    }

    /// A saved Claude account whose linked CLI profile is signed out: the same step, with the
    /// profile in the command.
    public static func claudeProfile(path: String) -> UsageSignInRemedy {
        UsageSignInRemedy(title: L10n.t(.usageProfileSignInTitle), instruction: L10n.t(.usageProfileSignInBody),
                          command: ClaudeProfileSignInHint.command(profilePath: path), note: nil,
                          provider: .claude, profilePath: path)
    }

    /// The variables that say where a tool keeps its sign-in — the ones its reading honours
    /// (`GrokUsage`, `OpenCodeUsage`, `DevinUsage`), and no others.
    static let homeVariables: [UsageProvider: [String]] = [
        .grok: ["GROK_HOME"],
        .opencode: ["OPENCODE_DATA_DIR", "XDG_DATA_HOME"],
        .devin: ["XDG_DATA_HOME", "XDG_CONFIG_HOME"],
    ]

    /// The line the button runs in Terminal: the command as it is shown, made to mean what the
    /// app's reading means. The CLI is run by the path the app found it at — the app looks in
    /// places Terminal's PATH may not have — and a tool whose reading follows a home variable of
    /// the app's environment is given that variable, so the sign-in lands where the reading
    /// looks. Nothing else of the environment is handed on. With no CLI found and no such
    /// variable, the line is the command as shown.
    public func runLine(cli: URL?, environment: [String: String]) -> String {
        var words: [String] = []
        if let profilePath {
            words.append("CLAUDE_CONFIG_DIR=" + ClaudeProfileSignInHint.shellQuoted(profilePath))
        } else if provider != .claude {
            for name in Self.homeVariables[provider] ?? [] {
                // Absolute paths only, as the readings take them.
                if let value = environment[name], value.hasPrefix("/") {
                    words.append(name + "=" + ClaudeProfileSignInHint.shellQuoted(value))
                }
            }
        }
        let typed = UsageText.cliCommand(provider).split(separator: " ").map(String.init)
        words.append(cli.map { ClaudeProfileSignInHint.shellQuoted($0.path) } ?? typed.first ?? "")
        words += typed.dropFirst()
        let line = words.joined(separator: " ")
        if profilePath == nil, provider == .claude {
            return "(unset CLAUDE_CONFIG_DIR; \(line))"
        }
        return line
    }

    /// The PATH the line runs with, around Terminal's own. In front of it, the CLI's own folders —
    /// where it stands, where its link leads — so a CLI that is a script for an interpreter (npm's
    /// `#!/usr/bin/env node`) starts with one installed with it, as its reading does. Then
    /// Terminal's, so the one the user chose — nvm's Node, say — comes before an older one in the
    /// folders the app looks in. After it, the PATH a usage read gives the CLI
    /// (`UsageChildEnvironment`), for an interpreter Terminal's PATH has not. Nil with no CLI
    /// found: the command is Terminal's to find.
    public static func searchPath(cli: URL?, home: URL) -> SignInScript.SearchPath? {
        guard let cli, let reading = UsageChildEnvironment.make(for: cli, home: home)["PATH"] else { return nil }
        var seen = Set<String>()
        let own = UsageChildEnvironment.launcherDirectories(for: cli)
            .map { $0.standardizedFileURL.path }
            .filter { seen.insert($0).inserted }
        return SignInScript.SearchPath(front: own.joined(separator: ":"), back: reading)
    }

    /// How long after the button a return to the app still asks for the reading again. A sign-in
    /// in Terminal and the browser takes a minute or two; one left unfinished is not asked
    /// about for the rest of the day.
    public static let rereadWindow: TimeInterval = 600

    /// Coming back to the app after the sign-in was started from here reads again, unasked —
    /// while that start is recent, and never when no sign-in was started.
    public static func rereadsOnReturn(startedAt: Date?, now: Date) -> Bool {
        guard let startedAt else { return false }
        return (0...rereadWindow).contains(now.timeIntervalSince(startedAt))
    }
}

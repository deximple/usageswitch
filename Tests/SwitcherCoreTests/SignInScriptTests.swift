import Foundation
import Testing
@testable import SwitcherCore

/// "Sign In in Terminal" hands Terminal a script that runs the tool's own sign-in command. The
/// app writes that one script and nothing else: it reads nothing the command prints and touches
/// no credential.
@Suite("The script that signs a tool in, in Terminal")
struct SignInScriptTests {
    private func sandbox() throws -> (root: URL, env: SwitcherEnvironment) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sign-in-script-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let env = SwitcherEnvironment(home: root, claudeAppURL: root.appendingPathComponent("Claude.app"),
                                      claudeUserData: root.appendingPathComponent("Claude"),
                                      claudeLogsDir: root.appendingPathComponent("Logs"),
                                      launchAgentsDir: root.appendingPathComponent("LaunchAgents"),
                                      storeDir: root.appendingPathComponent("store"))
        return (root, env)
    }

    private func mode(_ url: URL) throws -> Int {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? -1
    }

    /// Runs the script the way the app runs anything: the bounded runner, ten seconds at most,
    /// with `terminalPATH` as the PATH it finds — a minimal one unless a test gives Terminal's.
    private func result(of script: URL, terminalPATH: String = "/usr/bin:/bin") -> UsageProcessResult {
        let request = UsageProcessRequest(executable: script, arguments: [], environment: ["PATH": terminalPATH],
                                          workingDirectory: FileManager.default.temporaryDirectory, timeout: 10)
        return SystemUsageProcessRunner().run(request)
    }

    /// The same, for a script that is to succeed: what it printed.
    private func run(_ script: URL, terminalPATH: String = "/usr/bin:/bin") -> [String] {
        let result = result(of: script, terminalPATH: terminalPATH)
        #expect(result.outcome == .exited(0))
        return result.lines
    }

    /// An interpreter a launcher names with `#!/usr/bin/env usageswitch-test-interpreter`, in
    /// `folder`: it says which one it is, and what it was given.
    private func interpreter(in folder: URL, saying name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("usageswitch-test-interpreter")
        try "#!/bin/zsh\nprint -r -- \"\(name) ${1:t} $2\"\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
    }

    /// A found CLI that is a script for that interpreter, as npm's are for `node`.
    private func launcher(in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let cli = folder.appendingPathComponent("fake-cli")
        try "#!/usr/bin/env usageswitch-test-interpreter\n".write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        return cli
    }

    /// The script the button writes for that CLI, with the PATH the app gives it, and its line.
    private func signInScript(for cli: URL, home: URL, env: SwitcherEnvironment) throws -> (line: String, url: URL) {
        let line = ClaudeProfileSignInHint.shellQuoted(cli.path) + " login"
        let url = try SignInScript.write(command: line, searchPath: UsageSignInRemedy.searchPath(cli: cli, home: home),
                                         provider: .cursor, env: env, fs: SafeFS(env: env))
        return (line, url)
    }

    /// The whole script: remove itself, say what it runs, run it.
    @Test func theScriptIsItsThreeLines() {
        #expect(SignInScript.text(command: "cursor-agent login") == """
        #!/bin/zsh
        # Written by UsageSwitch when you chose to sign in in Terminal. It runs the tool's own
        # sign-in command and nothing else, and UsageSwitch reads nothing from it.
        rm -f -- "$0"
        print -r -- 'UsageSwitch: cursor-agent login'
        cursor-agent login

        """)
    }

    /// With a PATH to give, it comes on a line of its own around Terminal's: the CLI's folders in
    /// front of it, the folders the app looks in after it, each quoted. The line that is said and
    /// run is the same as without it.
    @Test func theCLIsFoldersComeBeforeTerminalsPATHAndTheAppsAfter() {
        let path = SignInScript.SearchPath(front: "/found here", back: "/usr/bin:/Users/o'brien/.local/bin")
        #expect(SignInScript.text(command: "cursor-agent login", searchPath: path) == """
        #!/bin/zsh
        # Written by UsageSwitch when you chose to sign in in Terminal. It runs the tool's own
        # sign-in command and nothing else, and UsageSwitch reads nothing from it.
        rm -f -- "$0"
        print -r -- 'UsageSwitch: cursor-agent login'
        export PATH='/found here'${PATH:+:$PATH}:'/usr/bin:/Users/o'\\''brien/.local/bin'
        cursor-agent login

        """)
    }

    /// It is written where the app keeps its own files, for the user alone, in a folder of its
    /// own, under the tool's name; writing it again replaces it.
    @Test func itIsWrittenInTheStoreForTheUserAlone() throws {
        let (root, env) = try sandbox()
        defer { try? FileManager.default.removeItem(at: root) }
        let fs = SafeFS(env: env)
        let url = try SignInScript.write(command: "true", provider: .cursor, env: env, fs: fs)
        #expect(url == env.storeDir.appendingPathComponent("run/sign-in-cursor.command"))
        #expect(try mode(url) == 0o700)
        #expect(try mode(url.deletingLastPathComponent()) == 0o700)
        let again = try SignInScript.write(command: "false", provider: .cursor, env: env, fs: fs)
        #expect(again == url)
        #expect(try String(contentsOf: url, encoding: .utf8) == SignInScript.text(command: "false"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
            == ["sign-in-cursor.command"])
    }

    /// Run, it says what it runs, runs it, and is gone: nothing runnable is left in the store.
    @Test func runItSaysWhatItRunsAndRemovesItself() throws {
        let (root, env) = try sandbox()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try SignInScript.write(command: "print -r -- ran", provider: .grok, env: env, fs: SafeFS(env: env))
        #expect(run(url) == ["UsageSwitch: print -r -- ran", "ran"])
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    /// A command that carries a path — a Claude profile's — keeps the path one argument, quote
    /// and space included, both where it is shown and where it runs.
    @Test func aPathWithAQuoteAndASpaceStaysOneArgument() throws {
        let (root, env) = try sandbox()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = "/tmp/it's a profile; echo broken"
        // The profile's command with a harmless program in place of the CLI: it prints what it was given.
        let command = ClaudeProfileSignInHint.command(profilePath: path)
            .replacingOccurrences(of: " claude auth login", with: " /usr/bin/printenv CLAUDE_CONFIG_DIR")
        let url = try SignInScript.write(command: command, provider: .claude, env: env, fs: SafeFS(env: env))
        #expect(run(url) == ["UsageSwitch: \(command)", path])
    }

    /// The line the button runs, end to end: a CLI found at a path with a space in it, for a tool
    /// whose home a variable names. The script runs that file, with that home, and the command's
    /// own argument — each one word.
    @Test func theFoundCLIRunsWithItsHomeAndItsArguments() throws {
        let (root, env) = try sandbox()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("found here", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let cli = folder.appendingPathComponent("grok")
        try "#!/bin/zsh\nprint -r -- \"args=$*\"\nprint -r -- \"home=$GROK_HOME\"\n".write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        let usage = AccountUsage(id: "grok:current", provider: .grok, accountRef: "current", label: "x", plan: nil, windows: [],
                                 state: .unavailable(.signInExpired), readAt: Date(timeIntervalSince1970: 0), toolVersion: nil)
        let line = try #require(UsageSignInRemedy.of(usage)).runLine(cli: cli, environment: ["GROK_HOME": "/tmp/grok home"])
        let url = try SignInScript.write(command: line, provider: .grok, env: env, fs: SafeFS(env: env))
        #expect(run(url) == ["UsageSwitch: \(line)", "args=login", "home=/tmp/grok home"])
    }

    /// A found CLI that is a script for an interpreter (`#!/usr/bin/env node`) starts with the one
    /// installed beside it — the one its reading starts it with — before one Terminal's PATH has.
    @Test func aLauncherStartsWithTheInterpreterBesideIt() throws {
        let (root, env) = try sandbox()
        defer { try? FileManager.default.removeItem(at: root) }
        let cli = try launcher(in: root.appendingPathComponent("found here", isDirectory: true))
        try interpreter(in: cli.deletingLastPathComponent(), saying: "beside")
        let terminal = root.appendingPathComponent("terminal", isDirectory: true)
        try interpreter(in: terminal, saying: "terminal")
        let (line, url) = try signInScript(for: cli, home: root, env: env)
        #expect(run(url, terminalPATH: terminal.path + ":/usr/bin:/bin") == ["UsageSwitch: \(line)", "beside fake-cli login"])
    }

    /// With none beside it, the one Terminal's PATH gives — the one the user chose, nvm's say —
    /// comes before one in the folders the app looks in, which may be older.
    @Test func thenTheInterpreterTerminalGivesBeforeTheAppsFolders() throws {
        let (root, env) = try sandbox()
        defer { try? FileManager.default.removeItem(at: root) }
        let cli = try launcher(in: root.appendingPathComponent("found here", isDirectory: true))
        try interpreter(in: root.appendingPathComponent(".local/bin", isDirectory: true), saying: "app")
        let terminal = root.appendingPathComponent("terminal", isDirectory: true)
        try interpreter(in: terminal, saying: "terminal")
        let (line, url) = try signInScript(for: cli, home: root, env: env)
        #expect(run(url, terminalPATH: terminal.path + ":/usr/bin:/bin") == ["UsageSwitch: \(line)", "terminal fake-cli login"])
    }

    /// Where Terminal's PATH has none, the folders the app looks in give one, as they give the
    /// reading one. Given no PATH, the CLI cannot start.
    @Test func andTheAppsFoldersWhereTerminalHasNone() throws {
        let (root, env) = try sandbox()
        defer { try? FileManager.default.removeItem(at: root) }
        let cli = try launcher(in: root.appendingPathComponent("found here", isDirectory: true))
        try interpreter(in: root.appendingPathComponent(".local/bin", isDirectory: true), saying: "app")
        let (line, url) = try signInScript(for: cli, home: root, env: env)
        #expect(run(url) == ["UsageSwitch: \(line)", "app fake-cli login"])

        let bare = try SignInScript.write(command: line, provider: .cursor, env: env, fs: SafeFS(env: env))
        #expect(result(of: bare).outcome == .exited(127))
    }

    /// Terminal could not be opened on it: the script will not run and remove itself, so it is
    /// taken away — that tool's alone — and taking away one that is not there is nothing.
    @Test func aScriptTerminalNeverTookIsRemoved() throws {
        let (root, env) = try sandbox()
        defer { try? FileManager.default.removeItem(at: root) }
        let fs = SafeFS(env: env)
        let url = try SignInScript.write(command: "true", provider: .cursor, env: env, fs: fs)
        let other = try SignInScript.write(command: "true", provider: .grok, env: env, fs: fs)
        SignInScript.discard(provider: .cursor, env: env, fs: fs)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(FileManager.default.fileExists(atPath: other.path))
        SignInScript.discard(provider: .cursor, env: env, fs: fs)
        #expect(FileManager.default.fileExists(atPath: other.path))
    }

    /// The default Claude CLI remedy clears an inherited `CLAUDE_CONFIG_DIR` from the terminal
    /// shell environment — even when the found CLI path contains `=` — so the sign-in still lands
    /// in `~/.claude`, where the reading looks.
    @Test func theDefaultClaudeRemedyClearsInheritedProfileVariable() throws {
        let (root, env) = try sandbox()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("dev=tools", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let cli = folder.appendingPathComponent("claude")
        try "#!/bin/zsh\nprint -r -- \"args=$*\"\nprint -r -- \"dir=${CLAUDE_CONFIG_DIR:-unset}\"\n"
            .write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        let usage = AccountUsage(id: "claude:cli", provider: .claude, accountRef: "cli", label: "x", plan: nil,
                                 windows: [], state: .unavailable(.noSignIn),
                                 readAt: Date(timeIntervalSince1970: 0), toolVersion: nil)
        let line = try #require(UsageSignInRemedy.of(usage)).runLine(cli: cli, environment: ["CLAUDE_CONFIG_DIR": "/tmp/other"])
        let url = try SignInScript.write(command: line, provider: .claude, env: env, fs: SafeFS(env: env))
        let request = UsageProcessRequest(executable: url, arguments: [],
                                          environment: ["PATH": "/usr/bin:/bin", "CLAUDE_CONFIG_DIR": "/tmp/from-shell"],
                                          workingDirectory: FileManager.default.temporaryDirectory, timeout: 10)
        let output = SystemUsageProcessRunner().run(request)
        #expect(output.outcome == .exited(0))
        #expect(output.lines == ["UsageSwitch: \(line)", "args=auth login", "dir=unset"])
    }

    /// One script per tool, named by the tool: nothing the user or a profile supplies is in the name.
    @Test(arguments: UsageProvider.allCases)
    func theFileIsNamedByTheTool(provider: UsageProvider) throws {
        let (root, env) = try sandbox()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(SignInScript.url(for: provider, env: env).lastPathComponent == "sign-in-\(provider.rawValue).command")
    }
}

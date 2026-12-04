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

    /// Runs the script the way the app runs anything: the bounded runner, a minimal PATH, ten
    /// seconds at most. Returns what it printed.
    private func run(_ script: URL) -> [String] {
        let request = UsageProcessRequest(executable: script, arguments: [], environment: ["PATH": "/usr/bin:/bin"],
                                          workingDirectory: FileManager.default.temporaryDirectory, timeout: 10)
        let result = SystemUsageProcessRunner().run(request)
        #expect(result.outcome == .exited(0))
        return result.lines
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

    /// With a PATH to give, it comes on a line of its own, in front of Terminal's: the line that
    /// is said and run is the same as without it.
    @Test func aPathToGiveComesInFrontOfTerminals() {
        #expect(SignInScript.text(command: "cursor-agent login", searchPath: "/found here:/usr/bin") == """
        #!/bin/zsh
        # Written by UsageSwitch when you chose to sign in in Terminal. It runs the tool's own
        # sign-in command and nothing else, and UsageSwitch reads nothing from it.
        rm -f -- "$0"
        print -r -- 'UsageSwitch: cursor-agent login'
        export PATH='/found here:/usr/bin'${PATH:+:$PATH}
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

    /// A found CLI that is a script for an interpreter (`#!/usr/bin/env node`) starts where
    /// Terminal's PATH has no such interpreter: it is given the PATH the app's reading gave it,
    /// and finds the interpreter beside it as the reading did. Without that PATH it cannot start.
    @Test func aLauncherFindsItsInterpreterAsTheReadingDid() throws {
        let (root, env) = try sandbox()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("found here", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let interpreter = folder.appendingPathComponent("usageswitch-test-interpreter")
        try "#!/bin/zsh\nprint -r -- \"interpreted ${1:t} $2\"\n".write(to: interpreter, atomically: true, encoding: .utf8)
        let cli = folder.appendingPathComponent("fake-cli")
        try "#!/usr/bin/env usageswitch-test-interpreter\n".write(to: cli, atomically: true, encoding: .utf8)
        for file in [interpreter, cli] {
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
        let line = ClaudeProfileSignInHint.shellQuoted(cli.path) + " login"
        let given = try SignInScript.write(command: line, searchPath: UsageSignInRemedy.searchPath(cli: cli, home: root),
                                           provider: .cursor, env: env, fs: SafeFS(env: env))
        #expect(run(given) == ["UsageSwitch: \(line)", "interpreted fake-cli login"])

        let bare = try SignInScript.write(command: line, provider: .cursor, env: env, fs: SafeFS(env: env))
        let request = UsageProcessRequest(executable: bare, arguments: [], environment: ["PATH": "/usr/bin:/bin"],
                                          workingDirectory: FileManager.default.temporaryDirectory, timeout: 10)
        #expect(SystemUsageProcessRunner().run(request).outcome == .exited(127))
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

    /// One script per tool, named by the tool: nothing the user or a profile supplies is in the name.
    @Test(arguments: UsageProvider.allCases)
    func theFileIsNamedByTheTool(provider: UsageProvider) throws {
        let (root, env) = try sandbox()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(SignInScript.url(for: provider, env: env).lastPathComponent == "sign-in-\(provider.rawValue).command")
    }
}

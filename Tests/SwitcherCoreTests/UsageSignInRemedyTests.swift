import Foundation
import Testing
@testable import SwitcherCore

/// A reading that needs the user to sign in again in Terminal: the details show a step to take —
/// the fact, what to do, the command to copy — not a sentence to read and retype.
@Suite("What to do when a tool's sign-in must be renewed")
struct UsageSignInRemedyTests {
    private func usage(_ provider: UsageProvider, _ state: UsageState, ref: String = "current") -> AccountUsage {
        AccountUsage(id: "\(provider.rawValue):\(ref)", provider: provider, accountRef: ref, label: "x",
                     plan: nil, windows: [], state: state, readAt: Date(timeIntervalSince1970: 0), toolVersion: nil)
    }

    /// The tools read through their own command-line sign-in, one sign-in each.
    private static let tools: [UsageProvider] = [.cursor, .grok, .gemini, .antigravity, .devin, .opencode, .copilot]

    /// A sign-in that ran out, or that the service refused, is fixed by one command: the remedy
    /// names it as it is typed, under the fact as its title.
    @Test(arguments: tools)
    func aSignInThatRanOutOrWasRefusedHasARemedy(provider: UsageProvider) throws {
        let expired = try #require(UsageSignInRemedy.of(usage(provider, .unavailable(.signInExpired))))
        #expect(expired.title == L10n.t(.usageRemedySignInExpired))
        #expect(expired.instruction == L10n.t(.usageRemedySignInBody))
        #expect(expired.command == UsageText.cliCommand(provider))

        let refused = try #require(UsageSignInRemedy.of(usage(provider, .failed(.signInRejected))))
        #expect(refused.title == L10n.t(.usageRemedySignInRejected))
        #expect(refused.command == UsageText.cliCommand(provider))
    }

    /// Cursor has two sign-ins, and the one made with an API key runs out in about an hour: its
    /// step says which one lasts, where the choice is made. No other tool has such a note.
    @Test func cursorsStepSaysWhichSignInLasts() throws {
        let cursor = try #require(UsageSignInRemedy.of(usage(.cursor, .unavailable(.signInExpired))))
        #expect(cursor.note == L10n.t(.usageRemedyCursorBrowser))
        #expect(try #require(UsageSignInRemedy.of(usage(.cursor, .failed(.signInRejected)))).note == cursor.note)
        for provider in Self.tools where provider != .cursor {
            #expect(try #require(UsageSignInRemedy.of(usage(provider, .unavailable(.signInExpired)))).note == nil)
        }
        #expect(UsageSignInRemedy.claudeProfile(path: "/tmp/p").note == nil)
        for language in AppLanguage.allCases {
            let note = L10n.string(.usageRemedyCursorBrowser, language: language)
            #expect(note.contains("60") && note.contains("API"), "\(language.rawValue)")
        }
    }

    /// Nothing else is fixed by signing in again, so nothing else gets the step: a reading that
    /// is fine, a tool that says nothing, a network failure, a tool never signed in.
    @Test func otherStatesHaveNoRemedy() {
        let states: [UsageState] = [
            .ok, .notReporting, .unavailable(.noSignIn), .unavailable(.cliMissing), .unavailable(.managed),
            .unavailable(.connectionRequired), .unavailable(.schemaChanged), .failed(.network), .failed(.timeout),
            .failed(.rateLimited), .failed(.refused),
        ]
        for state in states {
            #expect(UsageSignInRemedy.of(usage(.cursor, state)) == nil, "\(state)")
        }
    }

    /// The bare command signs the default sign-in in. An account that lives in a home or a
    /// profile of its own would be sent to the wrong place by it, so it gets no such step: a
    /// Codex account is signed in from the Codex tab, a Claude profile with its own command.
    @Test func anAccountWithAHomeOfItsOwnHasNoBareCommand() throws {
        #expect(UsageSignInRemedy.of(usage(.codex, .failed(.signInRejected), ref: "standard")) == nil)
        #expect(UsageSignInRemedy.of(usage(.claude, .unavailable(.signInExpired), ref: "app:a__b")) == nil)
        #expect(UsageSignInRemedy.of(usage(.claude, .unavailable(.noSignIn), ref: "app:a__b")) == nil)
        // The default Claude CLI is one sign-in, like the other tools' — and when it is signed
        // out, signing in with `claude auth login` (with CLAUDE_CONFIG_DIR unset so it targets
        // ~/.claude even when a shell exports another profile) is the direct remedy.
        #expect(UsageSignInRemedy.of(usage(.claude, .unavailable(.signInExpired), ref: "cli"))?.command
            == "(unset CLAUDE_CONFIG_DIR; claude auth login)")
        let signedOut = try #require(UsageSignInRemedy.of(usage(.claude, .unavailable(.noSignIn), ref: "cli")))
        #expect(signedOut.title == L10n.t(.usageRemedyNoSignIn))
        #expect(signedOut.instruction == L10n.t(.usageRemedyNoSignInBody))
        #expect(signedOut.command == "(unset CLAUDE_CONFIG_DIR; claude auth login)")
        #expect(signedOut.note == nil)
        #expect(signedOut.runLine(cli: nil, environment: ["CLAUDE_CONFIG_DIR": "/elsewhere"])
            == "(unset CLAUDE_CONFIG_DIR; claude auth login)")
        #expect(signedOut.runLine(cli: URL(fileURLWithPath: "/Volumes/Dev=Tools/bin/claude"),
                                  environment: ["CLAUDE_CONFIG_DIR": "/elsewhere"])
            == "(unset CLAUDE_CONFIG_DIR; '/Volumes/Dev=Tools/bin/claude' auth login)")
    }

    /// A saved Claude account whose linked profile is signed out: the same step, with the
    /// profile in the command.
    @Test func aClaudeProfilesRemedyCarriesTheProfile() {
        let remedy = UsageSignInRemedy.claudeProfile(path: "/Users/someone/.claude work")
        #expect(remedy.title == L10n.t(.usageProfileSignInTitle))
        #expect(remedy.instruction == L10n.t(.usageProfileSignInBody))
        #expect(remedy.command == "CLAUDE_CONFIG_DIR='/Users/someone/.claude work' claude auth login")
    }

    // MARK: - What the button runs

    private func expired(_ provider: UsageProvider) throws -> UsageSignInRemedy {
        try #require(UsageSignInRemedy.of(usage(provider, .unavailable(.signInExpired))))
    }

    /// The app finds a tool's CLI in places Terminal's PATH may not have. The button runs the CLI
    /// by the path it was found at — one word, however the path is spelt — with the command's
    /// own arguments. Where the app found none, Terminal is left to find the name.
    @Test func theButtonRunsTheCLITheAppFound() throws {
        let cursor = try expired(.cursor)
        let found = URL(fileURLWithPath: "/Users/someone/.local/share/cursor-agent/versions/2026.11/cursor-agent")
        #expect(cursor.runLine(cli: found, environment: [:])
            == "'/Users/someone/.local/share/cursor-agent/versions/2026.11/cursor-agent' login")
        #expect(cursor.runLine(cli: nil, environment: [:]) == "cursor-agent login")
        let odd = URL(fileURLWithPath: "/Applications/Dev Tools/it's/devin")
        #expect(try expired(.devin).runLine(cli: odd, environment: [:])
            == "'/Applications/Dev Tools/it'\\''s/devin' auth login")
        // What is shown and copied stays the command as it is typed.
        #expect(cursor.command == "cursor-agent login")
    }

    /// With nothing found and nothing set, what runs is what is shown — for every tool.
    @Test(arguments: tools)
    func withNothingFoundTheButtonRunsWhatIsShown(provider: UsageProvider) throws {
        let remedy = try expired(provider)
        #expect(remedy.runLine(cli: nil, environment: [:]) == remedy.command)
        #expect(remedy.runLine(cli: nil, environment: ["PATH": "/usr/bin", "HOME": "/Users/someone"]) == remedy.command)
    }

    /// A tool whose sign-in lives where a variable says — the variable its reading honours — is
    /// signed in there: the app's reading and Terminal's sign-in mean the same home. Only that
    /// tool's own variables, only absolute paths, and nothing else of the app's environment.
    @Test func theSignInLandsWhereTheReadingLooks() throws {
        let environment = [
            "GROK_HOME": "/Users/someone/.grok work", "OPENCODE_DATA_DIR": "/data/opencode", "XDG_DATA_HOME": "/xdg/data",
            "XDG_CONFIG_HOME": "/xdg/config", "PATH": "/usr/bin", "ANTHROPIC_API_KEY": "not-for-terminal",
            "CLAUDE_CONFIG_DIR": "/elsewhere",
        ]
        #expect(try expired(.grok).runLine(cli: nil, environment: environment)
            == "GROK_HOME='/Users/someone/.grok work' grok login")
        #expect(try expired(.opencode).runLine(cli: nil, environment: environment)
            == "OPENCODE_DATA_DIR='/data/opencode' XDG_DATA_HOME='/xdg/data' opencode auth login")
        #expect(try expired(.devin).runLine(cli: nil, environment: environment)
            == "XDG_DATA_HOME='/xdg/data' XDG_CONFIG_HOME='/xdg/config' devin auth login")
        for provider in [UsageProvider.cursor, .gemini, .antigravity, .copilot] {
            let remedy = try expired(provider)
            #expect(remedy.runLine(cli: nil, environment: environment) == remedy.command, "\(provider)")
        }
        // A relative path is not a home the reading honours, so it is not handed on.
        #expect(try expired(.grok).runLine(cli: nil, environment: ["GROK_HOME": "relative/home"]) == "grok login")
        for provider in Self.tools {
            #expect(!(try expired(provider).runLine(cli: nil, environment: environment)).contains("not-for-terminal"))
        }
    }

    /// A Claude profile's sign-in names the profile and nothing of the environment's, and runs
    /// the CLI the app found.
    @Test func aProfilesButtonRunsTheFoundCLIForThatProfile() {
        let remedy = UsageSignInRemedy.claudeProfile(path: "/Users/someone/.claude work")
        #expect(remedy.runLine(cli: nil, environment: ["CLAUDE_CONFIG_DIR": "/elsewhere"]) == remedy.command)
        #expect(remedy.runLine(cli: URL(fileURLWithPath: "/opt/homebrew/bin/claude"), environment: [:])
            == "CLAUDE_CONFIG_DIR='/Users/someone/.claude work' '/opt/homebrew/bin/claude' auth login")
    }

    /// The CLI the button runs is given its own folder in front of Terminal's PATH, and the PATH
    /// a usage read gives it after Terminal's: an interpreter installed with it comes first, then
    /// the user's own, then one in the folders the app looks in. With no CLI found, there is none
    /// to give: the command is Terminal's to find.
    @Test func theFoundCLIIsGivenItsFolderFirstAndTheReadingsPATHLast() throws {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let cli = URL(fileURLWithPath: "/Users/someone/.npm-global/bin/claude")
        let path = try #require(UsageSignInRemedy.searchPath(cli: cli, home: home))
        #expect(path.front == "/Users/someone/.npm-global/bin")
        #expect(path.back == UsageChildEnvironment.make(for: cli, home: home)["PATH"])
        #expect(UsageSignInRemedy.searchPath(cli: nil, home: home) == nil)
    }

    /// A CLI that is a link — npm's `bin/tool -> ../lib/…/cli.js` — has the folder it leads to
    /// among its own as well, as its reading has.
    @Test func aLinkedCLIsOwnFoldersIncludeWhereItLeads() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sign-in-path-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        let target = root.appendingPathComponent("lib/pkg/dist", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "#!/usr/bin/env node\n".write(to: target.appendingPathComponent("cli.js"), atomically: true, encoding: .utf8)
        let cli = bin.appendingPathComponent("tool")
        try FileManager.default.createSymbolicLink(atPath: cli.path, withDestinationPath: "../lib/pkg/dist/cli.js")
        #expect(try #require(UsageSignInRemedy.searchPath(cli: cli, home: root)).front == bin.path + ":" + target.path)
    }

    /// Coming back to the app reads again only when a sign-in was started from the step, and only
    /// while that start is recent: a sign-in left unfinished is not asked about for the rest of
    /// the day, every time the app comes to the front.
    @Test func comingBackReadsAgainOnlyWhileTheSignInIsRecent() {
        let start = Date(timeIntervalSince1970: 10_000)
        let window = UsageSignInRemedy.rereadWindow
        #expect(window == 600)
        #expect(!UsageSignInRemedy.rereadsOnReturn(startedAt: nil, now: start))
        #expect(UsageSignInRemedy.rereadsOnReturn(startedAt: start, now: start.addingTimeInterval(1)))
        #expect(UsageSignInRemedy.rereadsOnReturn(startedAt: start, now: start.addingTimeInterval(window)))
        #expect(!UsageSignInRemedy.rereadsOnReturn(startedAt: start, now: start.addingTimeInterval(window + 1)))
        // A clock that was set back is not a recent start.
        #expect(!UsageSignInRemedy.rereadsOnReturn(startedAt: start, now: start.addingTimeInterval(-5)))
    }

    /// The step's title is the fact the list already states for that reading — the same words,
    /// in every language — so the list and the details never name one state two ways.
    @Test(arguments: AppLanguage.allCases)
    func theTitleIsTheListsOwnWords(language: AppLanguage) {
        let command = "cursor-agent login"
        let pairs: [(L10nKey, L10nKey)] = [(.usageRemedyNoSignIn, .usageReasonNoSignIn),
                                           (.usageRemedySignInExpired, .usageReasonSignInExpired),
                                           (.usageRemedySignInRejected, .usageReasonSignInRejected)]
        for (title, reason) in pairs {
            let words = L10n.string(title, language: language)
            #expect(!words.isEmpty)
            #expect(L10n.string(reason, language: language, [command]).hasPrefix(words), "\(language.rawValue)")
        }
    }

    /// The step's three buttons stand on one line of the details (460 wide, 16 either side) in
    /// every language, with the longer of the refresh button's two labels: the filled one that
    /// signs in, then copy, then refresh. The app's small buttons are 11pt with 10pt either side.
    @Test(arguments: AppLanguage.allCases)
    func theThreeButtonsFitOneLine(language: AppLanguage) {
        func button(_ key: L10nKey, _ weight: TextStyle.Weight = .medium) -> Double {
            TextStyle(size: 11, weight: weight).width(of: L10n.string(key, language: language)) + 20
        }
        let copy = max(button(.usageProfileSignInCopy), button(.usageProfileSignInCopied))
        let refresh = max(button(.uiRefresh), button(.usageRefreshing))
        #expect(button(.usageRemedySignInRun, .semibold) + 8 + copy + 8 + refresh <= 460 - 32, "\(language.rawValue)")
    }

    // MARK: - In the details

    private func source(_ name: String) throws -> String {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ClaudeSwitcher")
        return try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    }

    /// The details draw the step from Core's rule, for a tool's sign-in and for a Claude profile
    /// alike, and say nothing twice around it: "No quota data" stands only where nothing above
    /// has said why, and the note that explains Cursor's rows needs rows to explain.
    @Test func theDetailsDrawTheStepAndSayNothingTwice() throws {
        let detail = try source("UsageDetailView.swift")
        #expect(detail.contains("UsageSignInRemedy.of(p.usage)"))
        #expect(detail.contains(".claudeProfile(path: binding.profilePath)"))
        #expect(detail.contains("UsageText.reason(for: p.usage) == nil"))
        #expect(detail.contains("if !p.usage.windows.isEmpty {"))
        #expect(detail.contains("!showsProfileRemedy(p), let reason"))
    }

    /// The button starts the sign-in one way only: Core's script, opened in Terminal. The app
    /// starts no process of its own for it, sends no Apple events, and reads nothing back; demo
    /// screens start nothing; and the reading is asked for again when the user comes back, by
    /// Core's rule. A script Terminal never took is removed, and the step says it could not open;
    /// a step that comes to show another sign-in forgets the one before.
    @Test func theButtonRunsTheToolsCommandInTerminalAndNothingElse() throws {
        let step = try source("UsageSignInRemedyView.swift")
        // What runs is Core's line: the CLI the app found for that tool, where its reading looks.
        #expect(step.contains("let cli = usage.installations.first { $0.provider == provider }?.cli"))
        #expect(step.contains("remedy.runLine(cli: cli, environment: ProcessInfo.processInfo.environment)"))
        #expect(step.contains("SignInTerminal.run(command: line, cli: cli, provider: provider)"))
        #expect(step.contains("let fs = SafeFS(env: env)"))
        // That CLI is given its own folders in front of Terminal's PATH, and its reading's after.
        #expect(step.contains("let searchPath = UsageSignInRemedy.searchPath(cli: cli, home: env.home)"))
        #expect(step.contains("SignInScript.write(command: command, searchPath: searchPath, provider: provider,"))
        #expect(step.contains("NSWorkspace.shared.open([script], withApplicationAt: terminal"))
        #expect(step.contains("\"com.apple.Terminal\""))
        #expect(step.components(separatedBy: "NSWorkspace.shared.open(").count == 2)
        for forbidden in ["Process(", "NSAppleScript", "NSAppleEventDescriptor", "posix_spawn", "Pipe()", "osascript"] {
            #expect(!step.contains(forbidden), "\(forbidden)")
        }
        #expect(step.contains("guard !usage.isDemo else { return }"))
        #expect(step.contains("if UsageSignInRemedy.rereadsOnReturn(startedAt: startedAt, now: Date()) { usage.requestRefresh() }"))
        #expect(step.contains("done.resume(returning: error == nil)"))
        #expect(step.contains("SignInScript.discard(provider: provider, env: env, fs: fs)"))
        #expect(step.contains(".onChange(of: remedy.command) { _, _ in\n            copied = false\n            couldNotOpen = false\n            startedAt = nil\n            opening = nil"))
        // The late answer is checked against the step's own state — a copy of the view keeps the
        // `remedy` it was made with, so comparing with that would always agree.
        #expect(step.contains("guard opening == command else { return }"))
        #expect(!step.contains("guard command == remedy.command"))
        #expect(step.contains("NSPasteboard.general.setString(remedy.command, forType: .string)"))
    }
}

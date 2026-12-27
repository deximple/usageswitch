import Foundation
import Testing
@testable import SwitcherCore

@Suite("Claude usage")
struct ClaudeUsageTests {
    /// 2026-11-04 21:00 Asia/Seoul (the reset text "Nov 6 at 12:59pm" is still ahead).
    let readAt = Date(timeIntervalSince1970: 1_793_793_600)

    static func lines(_ fixture: String) -> [String] {
        fixture.split(whereSeparator: \.isNewline).map(String.init)
    }

    /// A collector reading from a temp home, empty managed-settings folders, and an explicit
    /// binary list (the real system locations must never leak into a test).
    func collector(home: URL, binaryPaths: [URL], runner: FakeUsageRunner,
                   managedFolder: URL? = nil, preferences: URL? = nil,
                   workingDirectory: URL = FileManager.default.temporaryDirectory,
                   served: ClaudeServedLimits? = nil) -> ClaudeUsageCollector {
        let scratch = home.appendingPathComponent("scratch", isDirectory: true)
        let managed = ClaudeManagedSettings(
            folder: managedFolder ?? scratch.appendingPathComponent("ClaudeCode", isDirectory: true),
            preferences: preferences ?? scratch.appendingPathComponent("ManagedPreferences", isDirectory: true))
        return ClaudeUsageCollector(runner: runner, home: home, managed: managed,
                                    binaryPaths: binaryPaths, workingDirectory: workingDirectory, now: { readAt },
                                    served: served)
    }

    // MARK: - Working directory (audit A-03)

    static let okAnswer = UsageFixture.claude_2_1_317
    static let notReportingAnswer = #"{"type":"result","subtype":"success","is_error":false,"result":"You are currently using your subscription to power your Claude Code usage"}"#

    func temporaryUsageSwitchItems() -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? [])
            .filter { $0.hasPrefix("usageswitch-") }.count
    }

    @Test func everyReadUsesTheSameWorkingDirectory() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let workDir = home.appendingPathComponent("cli-workdir/claude", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        let runner = fakeRunner(answering: Self.okAnswer)
        let collector = collector(home: home, binaryPaths: [try makeBinary(home: home)], runner: runner,
                                  workingDirectory: workDir)
        _ = collector.collect()
        _ = collector.collect()
        #expect(runner.requests.map(\.workingDirectory) == [workDir, workDir])
        #expect(FileManager.default.fileExists(atPath: workDir.path)) // never removed
    }

    @Test func aReadCreatesNothingUnderTheTemporaryDirectory() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let before = temporaryUsageSwitchItems()
        let runner = FakeUsageRunner()
        let seenDuringRun = LockedBox(0)
        runner.respond = { [self] _ in
            seenDuringRun.set(temporaryUsageSwitchItems())
            return UsageProcessResult(lines: Self.lines(Self.okAnswer), outcome: .stopped)
        }
        _ = collector(home: home, binaryPaths: [try makeBinary(home: home)], runner: runner, workingDirectory: home).collect()
        #expect(runner.requests.count == 1)
        #expect(seenDuringRun.get() == before)
        #expect(temporaryUsageSwitchItems() == before)
    }

    @Test func aMissingWorkingDirectoryIsNotReportedAsAMissingCLI() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let runner = fakeRunner(answering: Self.okAnswer)
        let missing = home.appendingPathComponent("no-such-dir", isDirectory: true)
        let usage = collector(home: home, binaryPaths: [try makeBinary(home: home)], runner: runner,
                              workingDirectory: missing).collect()
        #expect(usage.state == .failed(.refused))
        #expect(runner.requests.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: missing.path)) // the collector never creates it
    }

    func fakeRunner(answering fixture: String, outcome: UsageProcessResult.Outcome = .stopped) -> FakeUsageRunner {
        let runner = FakeUsageRunner()
        runner.respond = { _ in UsageProcessResult(lines: Self.lines(fixture), outcome: outcome) }
        return runner
    }

    /// An executable `claude` in the temp home's `.local/bin`.
    @discardableResult
    func makeBinary(home: URL, versioned: Bool = false) throws -> URL {
        let fm = FileManager.default
        if versioned {
            let real = home.appendingPathComponent(".local/share/claude/versions/2.1.317")
            try fm.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("#!/bin/sh\n".utf8).write(to: real)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: real.path)
            let link = home.appendingPathComponent(".local/bin/claude")
            try fm.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: link, withDestinationURL: real)
            return link
        }
        let binary = home.appendingPathComponent(".local/bin/claude")
        try fm.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: binary)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        return binary
    }

    func tempHome(_ name: String = UUID().uuidString) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("us-tests-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("2.1.317 fixture: two weekly windows, plan-wide and Fable")
    func liveFixture() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let binary = try makeBinary(home: home, versioned: true)
        let runner = fakeRunner(answering: UsageFixture.claude_2_1_317)
        let usage = collector(home: home, binaryPaths: [binary], runner: runner).collect()
        #expect(usage.state == .ok)
        #expect(usage.id == "claude:cli")
        #expect(usage.label == "CLI sign-in")
        #expect(usage.toolVersion == "2.1.317")
        #expect(usage.windows.count == 2)
        #expect(usage.windows.map(\.kind) == [.weekly, .weekly])
        #expect(usage.windows.map(\.scope) == [nil, "Fable"])
        #expect(usage.windows.map(\.usedPercent) == [75, 3])
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Seoul"))
        let expected = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 6,
                                                                       hour: 12, minute: 59)))
        #expect(usage.windows[0].resetsAt == expected)
    }

    @Test("a time-only reset means its next occurrence — after 7:40pm, tomorrow")
    func timeOnlyResetRollsToNextDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Seoul"))
        let evening = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 4,
                                                                      hour: 21, minute: 0)))
        let result = ClaudeUsageText.windows(
            "Current session: 40% used · resets 7:40pm (Asia/Seoul)", readAt: evening)
        let windows = try #require(try? result.get())
        #expect(windows.count == 1)
        #expect(windows[0].kind == .session)
        #expect(windows[0].durationMinutes == 300)
        let expected = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 5,
                                                                       hour: 19, minute: 40)))
        #expect(windows[0].resetsAt == expected)
        // Before 7:40pm the same text means tonight.
        let afternoon = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 4,
                                                                        hour: 15, minute: 0)))
        let same = try #require(try? ClaudeUsageText.windows(
            "Current session: 40% used · resets 7:40pm (Asia/Seoul)", readAt: afternoon).get())
        #expect(same[0].resetsAt == calendar.date(from: DateComponents(year: 2026, month: 11, day: 4,
                                                                      hour: 19, minute: 40)))
    }

    /// What the panel text reads as at a moment given in UTC.
    private func windows(_ panel: String, at moment: String) throws -> [UsageWindow] {
        try ClaudeUsageText.windows(panel, readAt: try #require(UsageJSON.isoDate(moment))).get()
    }

    @Test("a reset in another year than the read is printed with its year", arguments: [
        ("Jan 1, 2027 at 3pm (Asia/Seoul)", "2026-12-25T05:30:00Z", "2027-01-01T06:00:00Z"),
        ("Jan 1, 2027 at 3:59pm (Asia/Seoul)", "2026-12-25T05:30:00Z", "2027-01-01T06:59:00Z"),
        // The clock of the zone it names, not this Mac's.
        ("Jan 1, 2027 at 12am (America/Los_Angeles)", "2026-12-31T20:00:00Z", "2027-01-01T08:00:00Z"),
        // A CLI run by Node writes a comma for "at".
        ("Jan 1, 2027, 3pm (Asia/Seoul)", "2026-12-25T05:30:00Z", "2027-01-01T06:00:00Z"),
        // Read on New Year's Day: the reset just past, not one a year ahead.
        ("Dec 31, 2026 at 3pm (Asia/Seoul)", "2027-01-01T03:00:00Z", "2026-12-31T06:00:00Z"),
        // The year it prints, even when another year's date is nearer.
        ("Jan 1, 2028 at 3pm (Asia/Seoul)", "2026-12-25T05:30:00Z", "2028-01-01T06:00:00Z"),
    ])
    func resetWithAYear(reset: String, readAt: String, expected: String) throws {
        let read = try windows("Current week (all models): 41% used · resets \(reset)", at: readAt)
        let moment: Date = try #require(UsageJSON.resetDateISO(expected))
        #expect(read == [UsageWindow(durationMinutes: 10080, usedPercent: 41, resetsAt: moment)])
    }

    @Test("a date without a year is the nearest one", arguments: [
        ("Jan 2 at 3pm (Asia/Seoul)", "2026-12-28T03:00:00Z", "2027-01-02T06:00:00Z"),
        ("Dec 30, 3pm (Asia/Seoul)", "2026-12-25T05:30:00Z", "2026-12-30T06:00:00Z"),
        // Printed just before midnight on New Year's Eve and read just after.
        ("Dec 31 at 11:59pm (Asia/Seoul)", "2026-12-31T15:00:05Z", "2026-12-31T14:59:00Z"),
        // Past by more than a day is still past, not 363 days ahead.
        ("Dec 23 at 3pm (Asia/Seoul)", "2026-12-25T07:00:00Z", "2026-12-23T06:00:00Z"),
        ("Feb 29 at 9am (UTC)", "2028-02-25T00:00:00Z", "2028-02-29T09:00:00Z"),
        // The day exists even when daylight saving time skips the hour: this year's, an hour on.
        ("Mar 8 at 2:30am (America/Los_Angeles)", "2026-03-05T00:00:00Z", "2026-03-08T10:30:00Z"),
    ])
    func resetWithoutAYear(reset: String, readAt: String, expected: String) throws {
        let read = try windows("Current week (all models): 41% used · resets \(reset)", at: readAt)
        let moment: Date = try #require(UsageJSON.resetDateISO(expected))
        #expect(read.map(\.resetsAt) == [moment])
    }

    @Test("a limit that prints no reset, or one this build can't read, is read without it", arguments: [
        "", " · resets next Friday (Asia/Seoul)", " · resets Jan 1, 2027 at 3pm",
        " · resets Jan 1, 2027 at 3pm (Etc/Unknown)", " · resets Feb 30, 2027 at 3pm (Asia/Seoul)",
    ])
    func limitWithoutAReadableReset(tail: String) throws {
        let read = try windows("Current session: 0% used\(tail)", at: "2026-12-25T05:30:00Z")
        #expect(read == [UsageWindow(durationMinutes: 300, usedPercent: 0, resetsAt: nil)])
    }

    @Test("a limit that was overrun is used up, not a changed format")
    func overrunLimit() throws {
        let read = try windows("Current week (Fable): 103% used · resets Dec 30 at 3pm (Asia/Seoul)",
                               at: "2026-12-25T05:30:00Z")
        #expect(read.map(\.scope) == ["Fable"])
        #expect(read.map(\.usedPercent) == [100])
    }

    @Test("one line whose limit can't be read still refuses the whole panel")
    func oneUnreadableLimit() {
        let panel = """
            Current week (all models): 41% used · resets Nov 6 at 12:59pm (Asia/Seoul)
            Current month: 100% used · resets Dec 1 at 9am (Asia/Seoul)
            """
        #expect(ClaudeUsageText.windows(panel, readAt: readAt) == .failure(.unreadable))
    }

    @Test("text parsing: no Current line is notReporting, an unknown Current line is unreadable")
    func textFailures() {
        let noWindows = ClaudeUsageText.windows("You are on the API plan\nNo limits to show", readAt: readAt)
        #expect(noWindows == .failure(.notReporting))
        let malformed = ClaudeUsageText.windows("Current week: 75% used, resets soon", readAt: readAt)
        #expect(malformed == .failure(.unreadable))
    }

    @Test("a hook event, a real model turn, turns or cost refuse the whole output")
    func outputRefusals() {
        let fixture = Self.lines(UsageFixture.claude_2_1_317)
        guard case .success(let text) = ClaudeUsageOutput.text(in: fixture) else {
            Issue.record("fixture should parse"); return
        }
        #expect(text.hasPrefix("You are currently using your subscription"))
        // each case: replace or prepend the offending line
        let hook = [#"{"type":"system","subtype":"hook_started"}"#] + fixture
        #expect(ClaudeUsageOutput.text(in: hook) == .failure(.stopped))
        let model = fixture.dropLast() + [#"{"type":"assistant","message":{"model":"claude-opus-5-5"}}"#,
                                          fixture.last!]
        #expect(ClaudeUsageOutput.text(in: Array(model)) == .failure(.stopped))
        let turns = fixture.dropLast() + [#"{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0,"result":"x"}"#]
        #expect(ClaudeUsageOutput.text(in: Array(turns)) == .failure(.stopped))
        let cost = fixture.dropLast() + [#"{"type":"result","subtype":"success","is_error":false,"num_turns":0,"total_cost_usd":0.01,"result":"x"}"#]
        #expect(ClaudeUsageOutput.text(in: Array(cost)) == .failure(.stopped))
        let error = fixture.dropLast() + [#"{"type":"result","subtype":"success","is_error":true,"num_turns":0,"total_cost_usd":0,"result":"x"}"#]
        #expect(ClaudeUsageOutput.text(in: Array(error)) == .failure(.unreadable))
        #expect(ClaudeUsageOutput.text(in: []) == .failure(.unreadable))
    }

    @Test("hook line and non-synthetic turn refuse the run; the stop predicate catches them")
    func collectorRefusals() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let binary = try makeBinary(home: home)
        let hooked = """
            {"type":"system","subtype":"hook_started"}
            {"type":"result","subtype":"success","is_error":false,"num_turns":0,"total_cost_usd":0,"result":"x"}
            """
        var runner = fakeRunner(answering: hooked)
        #expect(collector(home: home, binaryPaths: [binary], runner: runner).collect().state == .unavailable(.refused))
        runner = FakeUsageRunner()
        _ = collector(home: home, binaryPaths: [binary], runner: runner).collect()
        let stop = try #require(runner.requests.first?.stopWhen)
        #expect(stop(#"{"type":"system","subtype":"hook_response"}"#))
        #expect(stop(#"{"type":"assistant","message":{"model":"claude-opus-5-5"}}"#))
        #expect(!stop(#"{"type":"assistant","message":{"model":"<synthetic>"}}"#))
        #expect(stop(#"{"type":"result","subtype":"success"}"#))
    }

    @Test("a CLI that is there but won't start is not 'not found' (audit B2-U-02)")
    func startFailureIsNotAMissingCLI() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let binary = try makeBinary(home: home)
        let runner = FakeUsageRunner()
        runner.respond = { _ in UsageProcessResult(lines: [], outcome: .failedToStart) }
        #expect(collector(home: home, binaryPaths: [binary], runner: runner).collect().state == .failed(.cliFailedToStart))
        // Gone by the time it was started: that one is missing.
        runner.respond = { _ in
            try? FileManager.default.removeItem(at: binary)
            return UsageProcessResult(lines: [], outcome: .failedToStart)
        }
        #expect(collector(home: home, binaryPaths: [binary], runner: runner).collect().state == .unavailable(.cliMissing))
    }

    @Test("no Current line is notReporting; a malformed one is schemaChanged")
    func collectorTextStates() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let binary = try makeBinary(home: home)
        @Sendable func output(_ text: String) -> String {
            #"{"type":"result","subtype":"success","is_error":false,"num_turns":0,"total_cost_usd":0,"result":""#
                + text + "\"}"
        }
        let runner = FakeUsageRunner()
        runner.respond = { _ in UsageProcessResult(lines: [output("Nothing to report here")], outcome: .stopped) }
        #expect(collector(home: home, binaryPaths: [binary], runner: runner).collect().state == .notReporting)
        runner.respond = { _ in UsageProcessResult(lines: [output("Current week: broken shape")], outcome: .stopped) }
        #expect(collector(home: home, binaryPaths: [binary], runner: runner).collect().state == .unavailable(.schemaChanged))
    }

    @Test("managed settings refuse before the binary ever runs")
    func managedRefusal() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let binary = try makeBinary(home: home)
        let managedFolder = home.appendingPathComponent("sys/Library/Application Support/ClaudeCode", isDirectory: true)
        try FileManager.default.createDirectory(at: managedFolder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: managedFolder.appendingPathComponent("managed-settings.json"))
        let runner = fakeRunner(answering: "")
        let usage = collector(home: home, binaryPaths: [binary], runner: runner,
                              managedFolder: managedFolder).collect()
        #expect(usage.state == .unavailable(.managed))
        #expect(runner.requests.isEmpty)
    }

    @Test("a managed-settings.d drop-in or a remote-settings copy also refuses")
    func managedVariants() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let binary = try makeBinary(home: home)
        let folder = home.appendingPathComponent("sys/ClaudeCode", isDirectory: true)
        let dropIns = folder.appendingPathComponent("managed-settings.d", isDirectory: true)
        try FileManager.default.createDirectory(at: dropIns, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: dropIns.appendingPathComponent("org.json"))
        let runner = fakeRunner(answering: "")
        #expect(collector(home: home, binaryPaths: [binary], runner: runner,
                          managedFolder: folder).collect().state == .unavailable(.managed))
        // clean drop-ins, but the account folder holds a server copy
        try? FileManager.default.removeItem(at: dropIns)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let claudeDir = home.appendingPathComponent(".claude", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: claudeDir.appendingPathComponent("remote-settings.json"))
        #expect(collector(home: home, binaryPaths: [binary], runner: runner,
                          managedFolder: folder).collect().state == .unavailable(.managed))
    }

    @Test("no binary means cliMissing; a non-versioned binary has no toolVersion")
    func discovery() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let runner = fakeRunner(answering: "")
        let missing = collector(home: home, binaryPaths: [home.appendingPathComponent(".local/bin/claude")],
                                runner: runner).collect()
        #expect(missing.state == .unavailable(.cliMissing))
        #expect(runner.requests.isEmpty)
        let binary = try makeBinary(home: home) // a plain file, not a versions/ symlink
        #expect(ClaudeUsageCollector.toolVersion(of: binary) == nil)
    }

    @Test("argv is the plan's fixed invocation; env drops CLAUDE_CONFIG_DIR and adds the four flags")
    func requestShape() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let binary = try makeBinary(home: home)
        let runner = fakeRunner(answering: "")
        _ = collector(home: home, binaryPaths: [binary], runner: runner).collect()
        let request = try #require(runner.requests.first)
        #expect(request.executable == binary)
        #expect(request.arguments == [
            "-p", "--setting-sources", "local", "--strict-mcp-config", "--no-session-persistence",
            "--settings", #"{"disableAllHooks":true,"disableClaudeAiConnectors":true}"#,
            "/usage", "--output-format", "stream-json", "--verbose",
        ])
        #expect(request.environment["CLAUDE_CONFIG_DIR"] == nil)
        #expect(request.environment["DISABLE_AUTOUPDATER"] == "1")
        #expect(request.environment["ENABLE_CLAUDEAI_MCP_SERVERS"] == "false")
        #expect(request.environment["CLAUDE_CODE_AUTO_CONNECT_IDE"] == "0")
        #expect(request.environment["CLAUDE_CODE_IDE_SKIP_AUTO_INSTALL"] == "1")
        #expect(request.stdinLines == nil)
        #expect(request.timeout == 60)
    }

    // MARK: - Who the default sign-in is

    /// `claude auth status --json` as the CLI prints it for a sign-in.
    private func statusJSON(loggedIn: Bool = true, org: String? = "org-1",
                            email: String? = "me@example.invalid") -> String {
        let values: [String: Any] = [
            "loggedIn": loggedIn, "authMethod": "oauth", "apiProvider": "firstParty",
            "analyticsDisabled": false, "projectsDirectory": "/p", "configDirectory": "/c",
            "email": email.map { $0 as Any } ?? NSNull(), "orgId": org.map { $0 as Any } ?? NSNull(),
            "orgName": "Org", "subscriptionType": "pro",
        ]
        let data = try! JSONSerialization.data(withJSONObject: values, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    /// The CLI itself says who it is signed in as: nothing of its sign-in is read from disk.
    @Test func theCLIItselfSaysWhoIsSignedIn() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let binary = try makeBinary(home: home)
        let runner = fakeRunner(answering: statusJSON(), outcome: .exited(0))
        let login = collector(home: home, binaryPaths: [binary], runner: runner, workingDirectory: home).signedInLogin()
        #expect(login == ClaudeDefaultCLI.Login(orgID: "org-1", email: "me@example.invalid"))
        #expect(runner.requests.count == 1)
        let request = try #require(runner.requests.first)
        #expect(request.executable == binary)
        #expect(request.arguments == ClaudeProfileUsageCollector.authStatusArguments)
        // The default sign-in: no profile folder is named.
        #expect(request.environment["CLAUDE_CONFIG_DIR"] == nil)
        #expect(request.workingDirectory == home)
    }

    /// Without an organization and an email there is nothing to compare an account with.
    @Test func aSignInThatCannotBeNamedIsNoSignIn() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let binary = try makeBinary(home: home)
        let answers: [(String, UsageProcessResult.Outcome)] = [
            (statusJSON(loggedIn: false), .exited(0)),
            (statusJSON(org: nil), .exited(0)),
            (statusJSON(email: nil), .exited(0)),
            ("not json", .exited(0)),
            (statusJSON(), .timedOut),
        ]
        for (answer, outcome) in answers {
            let runner = fakeRunner(answering: answer, outcome: outcome)
            #expect(collector(home: home, binaryPaths: [binary], runner: runner,
                              workingDirectory: home).signedInLogin() == nil, "\(answer.prefix(30)) \(outcome)")
        }
    }

    /// Where the usage read is not run, the question is not asked either.
    @Test func theCLIIsNotAskedWhereItIsNotRun() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let noBinary = fakeRunner(answering: statusJSON(), outcome: .exited(0))
        #expect(collector(home: home, binaryPaths: [], runner: noBinary, workingDirectory: home).signedInLogin() == nil)
        #expect(noBinary.requests.isEmpty)

        let binary = try makeBinary(home: home)
        let folder = home.appendingPathComponent("managed", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appendingPathComponent("managed-settings.json"))
        let managed = fakeRunner(answering: statusJSON(), outcome: .exited(0))
        #expect(collector(home: home, binaryPaths: [binary], runner: managed, managedFolder: folder,
                          workingDirectory: home).signedInLogin() == nil)
        #expect(managed.requests.isEmpty)
    }

    // MARK: - The reading says which saved account the CLI is

    private let saved = [
        ClaudeDefaultCLI.Account(id: "u1__org-1", orgUuid: "org-1", email: "me@example.invalid"),
        ClaudeDefaultCLI.Account(id: "u2__org-2", orgUuid: "org-2", email: "other@example.invalid"),
    ]

    /// Answers `auth status` with `statuses` in turn (the last one again after that) and the usage
    /// read with `usageAnswer` (the 2.1.317 screen by default).
    private func signInRunner(statuses: [String],
                              usageAnswer: String = UsageFixture.claude_2_1_317,
                              usageOutcome: UsageProcessResult.Outcome = .stopped) -> FakeUsageRunner {
        let runner = FakeUsageRunner()
        let asked = LockedBox(0)
        runner.respond = { request in
            guard request.arguments == ClaudeProfileUsageCollector.authStatusArguments else {
                return UsageProcessResult(lines: Self.lines(usageAnswer), outcome: usageOutcome)
            }
            let index = asked.get()
            asked.set(index + 1)
            return UsageProcessResult(lines: Self.lines(statuses[min(index, statuses.count - 1)]),
                                      outcome: .exited(0))
        }
        return runner
    }

    private func isAuthStatus(_ request: UsageProcessRequest) -> Bool {
        request.arguments == ClaudeProfileUsageCollector.authStatusArguments
    }

    /// Asked before and after the limits are read; both answers name the same saved account, and
    /// the reading says so. The reading itself is what a plain read returns.
    @Test func theReadingSaysWhichSavedAccountTheCLIIs() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let binary = try makeBinary(home: home)
        let runner = signInRunner(statuses: [statusJSON()])
        let usage = collector(home: home, binaryPaths: [binary], runner: runner, workingDirectory: home)
            .collect(among: saved)
        #expect(runner.requests.map(isAuthStatus) == [true, false, true])
        #expect(usage.defaultCLIAccountID == "u1__org-1")
        let plain = collector(home: home, binaryPaths: [binary], runner: fakeRunner(answering: UsageFixture.claude_2_1_317),
                              workingDirectory: home).collect()
        #expect(usage.id == plain.id)
        #expect(usage.windows == plain.windows)
        #expect(usage.state == .ok)
    }

    /// The CLI named another person than the numbers on the row belong to, and its limits could not be read:
    /// those numbers are not held, whether or not that person is saved, and nor is "in use" on the old account.
    @Test func aFailedReadOfSomeoneElseHoldsNoNumbers() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let binary = try makeBinary(home: home)
        func read(_ statuses: String..., failing: Bool = true) -> AccountUsage {
            let runner = signInRunner(statuses: statuses, usageOutcome: failing ? .timedOut : .stopped)
            return collector(home: home, binaryPaths: [binary], runner: runner, workingDirectory: home).collect(among: saved)
        }
        func row(_ fresh: AccountUsage, after previous: AccountUsage) -> AccountUsage {
            UsageReadMerge.merged(fresh, onto: previous, now: readAt)
        }
        let me = statusJSON(), other = statusJSON(org: "org-2", email: "other@example.invalid")
        let new = statusJSON(org: "org-9", email: "new@example.invalid"), out = statusJSON(loggedIn: false)
        let mine = read(me, failing: false)
        #expect(mine.state == .ok && mine.defaultCLIAccountID == "u1__org-1")
        // The same person, or an answer that names no one.
        #expect(row(read(me), after: mine).isHeld)
        #expect(row(read(me, "not json"), after: mine).isHeld)
        #expect(row(read("not json"), after: mine).isHeld)
        // Someone who is not saved, someone else by the end of the read, no one by the end of it.
        for (fresh, state) in [(read(new), UsageState.failed(.timeout)), (read(me, new), .failed(.timeout)),
                               (read(me, other), .failed(.timeout)), (read(other, "not json"), .failed(.timeout)),
                               (read(me, out), .unavailable(.noSignIn))] {
            let shown = row(fresh, after: mine)
            #expect(shown.state == state && shown.windows.isEmpty && shown.defaultCLIAccountID == nil)
        }
        // By the end of a good read it was someone else: those numbers are no one's.
        for fresh in [read(me), read(other)] {
            #expect(row(fresh, after: read(me, other, failing: false)).windows.isEmpty)
        }
        // Two people who are not saved are told apart too.
        let theirs = read(new, failing: false)
        #expect(theirs.state == .ok && row(read(new), after: theirs).isHeld)
        #expect(row(read(statusJSON(org: "org-9", email: "New@Example.invalid")), after: theirs).isHeld)
        for third in [statusJSON(org: "org-9", email: "third@example.invalid"),
                      statusJSON(org: "org-8", email: "new@example.invalid")] {
            #expect(row(read(third), after: theirs).windows.isEmpty)
        }
    }

    /// The same person at both reads: their numbers are held though the CLI did not say who it was by the end of the
    /// good read, and though they were saved, or no longer were, only by the failed one. The row is then of the
    /// account the failed read named.
    @Test func numbersAreHeldForThePersonWhetherSavedOrNot() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let binary = try makeBinary(home: home)
        func read(_ statuses: String..., failing: Bool = false, among accounts: [ClaudeDefaultCLI.Account]) -> AccountUsage {
            let runner = signInRunner(statuses: statuses, usageOutcome: failing ? .timedOut : .stopped)
            return collector(home: home, binaryPaths: [binary], runner: runner, workingDirectory: home).collect(among: accounts)
        }
        let me = statusJSON(), others = [saved[1]]
        let named = read(me, failing: true, among: saved), unsaved = read(me, failing: true, among: others)
        for (good, failed, account) in [(read(me, "not json", among: saved), named, "u1__org-1"),
                                        (read(me, among: others), named, "u1__org-1"),
                                        (read(me, among: saved), unsaved, "u1__org-1"),
                                        (read(me, among: others), unsaved, nil)] {
            let shown = UsageReadMerge.merged(failed, onto: good, now: readAt)
            #expect(good.state == .ok && shown.isHeld && shown.windows == good.windows)
            #expect(shown.defaultCLIAccountID == account)
            // Ten minutes on they are greyed on the same row.
            let late = UsageReadMerge.merged(failed, onto: good, now: readAt.addingTimeInterval(700))
            #expect(late.showsLastKnown && late.defaultCLIAccountID == account)
        }
        // Someone else's failed read names no one's numbers.
        let other = read(statusJSON(org: "org-2", email: "other@example.invalid"), failing: true, among: saved)
        #expect(UsageReadMerge.merged(other, onto: read(me, "not json", among: saved), now: readAt).windows.isEmpty)
    }

    /// With no saved account there is nothing to compare an answer with, so the CLI is not asked.
    @Test func withNoSavedAccountTheCLIIsNotAskedWhoItIs() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let runner = signInRunner(statuses: [statusJSON()])
        let usage = collector(home: home, binaryPaths: [try makeBinary(home: home)], runner: runner,
                              workingDirectory: home).collect(among: [])
        #expect(runner.requests.map(isAuthStatus) == [false])
        #expect(usage.defaultCLIAccountID == nil)
        #expect(usage.state == .ok)
    }

    /// A sign-in that is none of the saved accounts is not asked a second time.
    @Test func aSignInThatIsNoSavedAccountIsAskedOnce() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let runner = signInRunner(statuses: [statusJSON(org: "org-9")])
        let usage = collector(home: home, binaryPaths: [try makeBinary(home: home)], runner: runner,
                              workingDirectory: home).collect(among: saved)
        #expect(runner.requests.map(isAuthStatus) == [true, false])
        #expect(usage.defaultCLIAccountID == nil)
        #expect(usage.state == .ok)
    }

    /// The sign-in changed while the limits were being read: the reading is no saved account's.
    @Test func aSignInThatChangedDuringTheReadIsNoOnes() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let changed = statusJSON(org: "org-2", email: "other@example.invalid")
        for after in [changed, statusJSON(loggedIn: false), "not json"] {
            let runner = signInRunner(statuses: [statusJSON(), after])
            let usage = collector(home: home, binaryPaths: [try makeBinary(home: home)], runner: runner,
                                  workingDirectory: home).collect(among: saved)
            #expect(runner.requests.map(isAuthStatus) == [true, false, true])
            #expect(usage.defaultCLIAccountID == nil, "\(after.prefix(40))")
            #expect(usage.state == .ok)
        }
    }

    /// The CLI said who it is both times but its limits could not be read: the failed reading
    /// still says whose it is, so the account's row can say why.
    @Test func aReadThatFailedStillSaysWhoseItIs() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let runner = signInRunner(statuses: [statusJSON()], usageOutcome: .timedOut)
        let usage = collector(home: home, binaryPaths: [try makeBinary(home: home)], runner: runner,
                              workingDirectory: home).collect(among: saved)
        #expect(usage.state == .failed(.timeout))
        #expect(usage.defaultCLIAccountID == "u1__org-1")
    }

    /// When `auth status` explicitly says the default CLI is signed out, `collect(among:)` reports
    /// `.noSignIn` straight away without launching `/usage`.
    @Test func aSignedOutDefaultCLIIsReportedAsNoSignInWithoutRunningUsage() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let binary = try makeBinary(home: home, versioned: true)
        let runner = signInRunner(statuses: [statusJSON(loggedIn: false)])
        let usage = collector(home: home, binaryPaths: [binary], runner: runner, workingDirectory: home)
            .collect(among: saved)
        #expect(usage.state == .unavailable(.noSignIn))
        #expect(usage.defaultCLIAccountID == nil)
        #expect(usage.toolVersion == "2.1.317")
        #expect(runner.requests.map(isAuthStatus) == [true])
    }

    /// Without saved accounts, `/usage` runs first; only when it reports no limits does `collect()`
    /// ask `auth status` to tell a signed-out CLI from a signed-in account with no subscription limits.
    @Test func plainCollectDistinguishesSignedOutFromNotReporting() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let binary = try makeBinary(home: home)

        let signedOut = signInRunner(statuses: [statusJSON(loggedIn: false)], usageAnswer: Self.notReportingAnswer)
        let outUsage = collector(home: home, binaryPaths: [binary], runner: signedOut, workingDirectory: home)
            .collect()
        #expect(outUsage.state == .unavailable(.noSignIn))
        #expect(signedOut.requests.map(isAuthStatus) == [false, true])

        for status in [statusJSON(), statusJSON(org: nil, email: nil), "not json"] {
            let signedInOrUnknown = signInRunner(statuses: [status], usageAnswer: Self.notReportingAnswer)
            let usage = collector(home: home, binaryPaths: [binary], runner: signedInOrUnknown, workingDirectory: home)
                .collect()
            #expect(usage.state == .notReporting, "\(status.prefix(30))")
            #expect(signedInOrUnknown.requests.map(isAuthStatus) == [false, true])
        }
    }

    /// If the default CLI signed out between the pre-check and the post-check and `/usage`
    /// reported no limits, the reading is `.noSignIn` and belongs to no saved account.
    @Test func signingOutMidReadWithNoLimitsReportsNoSignIn() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let runner = signInRunner(statuses: [statusJSON(), statusJSON(loggedIn: false)],
                                  usageAnswer: Self.notReportingAnswer)
        let usage = collector(home: home, binaryPaths: [try makeBinary(home: home)], runner: runner,
                              workingDirectory: home).collect(among: saved)
        #expect(runner.requests.map(isAuthStatus) == [true, false, true])
        #expect(usage.state == .unavailable(.noSignIn))
        #expect(usage.defaultCLIAccountID == nil)
    }

    // MARK: - An answer the CLI repeats

    static let panel = "Current week (all models): 40% used · resets Nov 6 at 12:59pm (Asia/Seoul)"
    /// The limits as the server sent them, then as the CLI leaves them when it could not ask.
    static let served = ClaudeUsageLimitsTests.stream(limits: [ClaudeUsageLimitsTests.limit(percent: 40)], panel: panel)
    static let repeated = ClaudeUsageLimitsTests.stream(limits: NSNull(), panel: panel)

    /// Two reads of one CLI signed in to the first saved account, whose answers are `first` and `second`.
    private func twoReads(_ first: [String], _ second: [String], afterwards status: String? = nil,
                          signIns: [[String]]? = nil, among accounts: [[ClaudeDefaultCLI.Account]]? = nil,
                          remembering served: ClaudeServedLimits? = ClaudeServedLimits()) throws -> [AccountUsage] {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let binary = try makeBinary(home: home, versioned: true)
        let statuses = signIns ?? [[statusJSON()], [statusJSON(), status ?? statusJSON()]]
        return zip(zip([first, second], statuses), accounts ?? [saved, saved]).map { read, accounts in
            let runner = signInRunner(statuses: read.1, usageAnswer: read.0.joined(separator: "\n"))
            return collector(home: home, binaryPaths: [binary], runner: runner, workingDirectory: home, served: served)
                .collect(among: accounts)
        }
    }

    /// Cut off, the CLI prints the numbers it got before and says nothing about their age: that is a read
    /// that got no answer, still of the account the CLI named.
    @Test func aRepeatedAnswerIsAFailedRead() throws {
        let reads = try twoReads(Self.served, Self.repeated)
        #expect(reads.map(\.state) == [.ok, .failed(.network)])
        #expect(reads.map { $0.windows.map(\.usedPercent) } == [[40], []])
        #expect(reads.map(\.defaultCLIAccountID) == ["u1__org-1", "u1__org-1"])
        // Received again, or never told apart: the numbers stand.
        #expect(try twoReads(Self.served, Self.served).map(\.state) == [.ok, .ok])
        #expect(try twoReads(Self.repeated, Self.repeated).map(\.state) == [.ok, .ok])
        #expect(try twoReads(Self.served, Self.repeated, remembering: nil).map(\.state) == [.ok, .ok])
    }

    /// The account was saved in the app, or deleted from it, in between: the answer is no newer for that.
    @Test func aRepeatedAnswerIsKnownWhetherTheAccountIsSavedOrNot() throws {
        let others = [saved[1]]
        for accounts in [[saved, others], [others, saved], [others, others], [saved, []]] {
            #expect(try twoReads(Self.served, Self.repeated, among: accounts).map(\.state) == [.ok, .failed(.network)])
        }
    }

    /// The sign-in changed while the list was read, so it may be of either: the next account's answer that only
    /// repeats it is not a new one.
    @Test func aRepeatedAnswerIsKnownAfterTheSignInChangedDuringARead() throws {
        let me = statusJSON(), other = statusJSON(org: "org-2", email: "other@example.invalid")
        for next in [me, other] {
            let reads = try twoReads(Self.served, Self.repeated, signIns: [[me, other], [next]])
            #expect(reads.map(\.state) == [.ok, .failed(.network)] && reads[0].defaultCLIAccountID == nil)
        }
    }

    /// Past an hour the CLI prints no limit at all. The account had limits a moment ago.
    @Test func anAnswerThatLostItsLimitsIsAFailedReadToo() throws {
        let silent = ClaudeUsageLimitsTests.stream(report: ["rate_limits": NSNull()], panel: "No limits")
        #expect(try twoReads(Self.served, silent).map(\.state) == [.ok, .failed(.network)])
        #expect(try twoReads(silent, silent).map(\.state) == [.notReporting, .notReporting])
    }

    /// A signed-out CLI leaves the limits out too: it is signed out, not cut off.
    @Test func aSignedOutCLIIsStillSignedOut() throws {
        let silent = ClaudeUsageLimitsTests.stream(report: ["rate_limits": NSNull()], panel: "No limits")
        for answer in [silent, Self.repeated] {
            #expect(try twoReads(Self.served, answer, afterwards: statusJSON(loggedIn: false)).last?.state == .unavailable(.noSignIn))
        }
    }

    /// Saying "couldn't connect" would hide that this build can't read the answer.
    @Test func aRepeatedAnswerInAnotherFormatStillSaysSo() throws {
        let unread = ClaudeUsageLimitsTests.stream(limits: NSNull(), panel: "Current week: broken shape")
        #expect(try twoReads(Self.served, unread).last?.state == .unavailable(.schemaChanged))
    }

    /// If `auth status` fails or is unreadable before `/usage`, `collect(among:)` falls back to
    /// running `/usage` once and returns whatever `/usage` produced without a second status check.
    @Test func anUnreadablePreCheckStillRunsUsageOnce() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let runner = signInRunner(statuses: ["not json"], usageAnswer: Self.notReportingAnswer)
        let usage = collector(home: home, binaryPaths: [try makeBinary(home: home)], runner: runner,
                              workingDirectory: home).collect(among: saved)
        #expect(runner.requests.map(isAuthStatus) == [true, false])
        #expect(usage.state == .notReporting)
        #expect(usage.defaultCLIAccountID == nil)
    }
}

final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func set(_ new: Value) { lock.lock(); value = new; lock.unlock() }
    func get() -> Value { lock.lock(); defer { lock.unlock() }; return value }
}

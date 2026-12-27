import Foundation
import Testing
@testable import SwitcherCore

@Suite("Usage readings")
struct UsageReadingsTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    /// Every limit here resets at once, this many seconds after the start.
    let reset: TimeInterval = 3 * 86_400

    /// One weekly limit; no number is a read that failed. Claude's rows name no sign-in.
    func row(_ id: String, _ used: Double?, at seconds: TimeInterval, login: String = "a") -> AccountUsage {
        let provider = UsageProvider.allCases.first { id.hasPrefix($0.rawValue + ":") }!
        return AccountUsage(id: id, provider: provider, accountRef: String(id.dropFirst(provider.rawValue.count + 1)),
                            label: "L", plan: nil,
                            windows: used.map { [UsageWindow(scope: nil, durationMinutes: 10080, usedPercent: $0,
                                                             resetsAt: start + reset)] } ?? [],
                            state: used == nil ? .failed(.timeout) : .ok, readAt: start + seconds, toolVersion: nil,
                            authentication: .subscription, identityKey: provider == .claude ? nil : login)
    }

    func installed(_ providers: UsageProvider...) -> [UsageInstallation] {
        providers.map { UsageInstallation(provider: $0, cli: URL(fileURLWithPath: "/bin/\($0.rawValue)"), app: nil) }
    }

    /// A tool's answer with one row, taken in the moment it was read.
    func publish(_ row: AccountUsage, to readings: inout UsageReadings) {
        readings.publish(row.provider, [row], now: row.readAt)
    }

    /// Two rounds, five minutes apart: every row at 40%, then at 46%. At that pace each is empty at 3,000 s.
    func climbing(_ ids: String..., secondLogin: String = "a") -> UsageReadings {
        var readings = UsageReadings()
        for round in [ids.map { row($0, 40, at: 0) }, ids.map { row($0, 46, at: 300, login: secondLogin) }] {
            let tools = UsageProvider.allCases.filter { tool in round.contains { $0.provider == tool } }
            readings.inventory(tools.flatMap { installed($0) })
            for tool in tools {
                readings.publish(tool, round.filter { $0.provider == tool }, now: round[0].readAt)
            }
        }
        return readings
    }

    func pace(_ readings: UsageReadings, _ id: String) -> UsagePace.Reading? { readings.pace[id + "/weekly/"] }

    @Test func twoReadsOfOneSignInGiveAVerdict() {
        #expect(pace(climbing("codex:standard"), "codex:standard") == .depleting(at: start + 3000))
    }

    @Test func aLoginChangeBreaksTheSlope() {
        #expect(pace(climbing("codex:standard", secondLogin: "b"), "codex:standard") == .unknown)
    }

    @Test func theNextRoundStartsFromWhatIsThere() {
        var readings = climbing("codex:standard")
        readings.inventory(installed(.codex))
        #expect(readings.usages.map(\.id) == ["codex:standard"])
        publish(row("codex:standard", 52, at: 600), to: &readings)
        #expect(pace(readings, "codex:standard") == .depleting(at: start + 3000))
    }

    @Test func oneToolsAnswerLeavesTheOthersAlone() {
        var readings = climbing("codex:standard")
        publish(row("claude:app:one", 10, at: 310), to: &readings)
        #expect(readings.usages.map(\.id) == ["claude:app:one", "codex:standard"])
        #expect(pace(readings, "codex:standard") == .depleting(at: start + 3000))
    }

    /// An account that was removed, or a tool with nothing left to list.
    @Test func aRowThatIsNotInTheAnswerLeaves() {
        var readings = climbing("codex:standard", "codex:m-1")
        publish(row("codex:standard", 52, at: 600), to: &readings)
        #expect(readings.usages.map(\.id) == ["codex:standard"])
        #expect(Array(readings.pace.keys) == ["codex:standard/weekly/"])
        readings.publish(.codex, [], now: start + 610)
        #expect(readings.usages.isEmpty && readings.pace.isEmpty)
    }

    /// The numbers are still current: they stand, with the failed read noted beside them, and so does the
    /// verdict worked out from them.
    @Test func aFailedReadHoldsTheNumbersAndTheirPace() throws {
        var readings = climbing("codex:standard")
        publish(row("codex:standard", nil, at: 600), to: &readings)
        let held = try #require(readings.usages.first)
        #expect(held.state == .ok && held.readAt == start + 300 && held.windows.map(\.usedPercent) == [46])
        #expect(held.attempt == UsageAttempt(at: start + 600, state: .failed(.timeout), asked: false, namedAt: start + 600))
        #expect(pace(readings, "codex:standard") == .depleting(at: start + 3000))
        // The next answer goes on from the reading that was held.
        publish(row("codex:standard", 52, at: 780), to: &readings)
        #expect(readings.usages.first?.attempt == nil)
        #expect(![nil, .unknown, .steady].contains(pace(readings, "codex:standard")))
    }

    /// The user pressed Refresh and it failed: the row says why at once, beside the numbers.
    @Test func aReadTheUserAskedForReachesTheRow() {
        var readings = climbing("codex:standard")
        readings.publish(.codex, [row("codex:standard", nil, at: 600)], asked: true, now: start + 600)
        #expect(readings.usages.first?.isHeld == true)
        #expect(readings.usages.first?.spokenState(now: start + 600) == .failed(.timeout))
    }

    /// Past ten minutes the numbers are no longer current, and nothing is worked out from them.
    @Test func aFailedSavedClaudeRowKeepsItsNumbersAndLosesItsPace() throws {
        let id = "claude:app:one"
        var readings = climbing(id)
        publish(row(id, nil, at: 960), to: &readings)
        let kept = try #require(readings.usages.first)
        #expect(kept.showsLastKnown && kept.windows.map(\.usedPercent) == [46] && kept.readAt == start + 300)
        #expect(pace(readings, id) == nil)
    }

    @Test func aKeptNumberLeavesWithItsReset() {
        let id = "claude:app:one"
        var readings = climbing(id)
        publish(row(id, nil, at: reset - 1), to: &readings)
        #expect(readings.usages.map(\.windows.count) == [1])
        publish(row(id, nil, at: reset), to: &readings)
        #expect(readings.usages.map(\.windows.count) == [0])
    }

    @Test func aToolThatIsGoneTakesOnlyItsOwn() {
        var readings = climbing("claude:app:one", "codex:standard")
        readings.inventory(installed(.claude))
        #expect(readings.installations == installed(.claude))
        #expect(readings.usages.map(\.id) == ["claude:app:one"])
        #expect(Array(readings.pace.keys) == ["claude:app:one/weekly/"])
        readings.inventory(installed(.claude, .codex))
        publish(row("codex:standard", 52, at: 600), to: &readings)
        #expect(pace(readings, "codex:standard") == .unknown)
    }

    @Test func whatIsNotInstalledLeavesEvenIfItWasNeverListed() {
        var readings = UsageReadings()
        publish(row("codex:standard", 40, at: 0), to: &readings)
        publish(row("codex:standard", 46, at: 300), to: &readings)
        readings.inventory(installed(.claude))
        #expect(readings.usages.isEmpty && readings.pace.isEmpty)
    }

    @Test func aWithdrawnConnectionTakesOnlyItsOwn() {
        var readings = climbing("codex:standard", "grok:current", "devin:current", "copilot:current")
        let now = start + 310
        let withdrawn = readings.connectionsChanged(enabled: [.devin], hidden: [.copilot], now: now)
        #expect(withdrawn == [.cursor, .grok, .gemini, .antigravity, .opencode, .copilot])
        // Copilot was turned off and leaves; Grok's row stays to offer the connection, and nothing that was read.
        #expect(readings.usages.map(\.id) == ["codex:standard", "grok:current", "devin:current"])
        #expect(readings.usages.first { $0.provider == .grok } == UsageCollection.connectionRequired(.grok, at: now))
        #expect(readings.pace.keys.sorted() == ["codex:standard/weekly/", "devin:current/weekly/"])
        readings.connectionsChanged(enabled: [.devin, .grok], hidden: [.copilot], now: now)
        publish(row("grok:current", 52, at: 600), to: &readings)
        #expect(pace(readings, "grok:current") == .unknown)
    }

    @Test func aChangedClaudeProfileTakesOnlyItsOwn() {
        var readings = climbing("claude:cli", "claude:app:one", "claude:app:one2", "claude:app:two")
        readings.claudeProfilesChanged(gone: ["claude:app:one", "claude:app:two"])
        #expect(readings.usages.map(\.id) == ["claude:cli", "claude:app:one2"])
        #expect(readings.pace.keys.sorted() == ["claude:app:one2/weekly/", "claude:cli/weekly/"])
        publish(row("claude:app:one", 52, at: 600), to: &readings)
        #expect(pace(readings, "claude:app:one") == .unknown)
    }

    @Test func forgettingThePaceKeepsTheRows() {
        var readings = climbing("codex:standard")
        readings.forgetPace()
        #expect(readings.usages.map(\.id) == ["codex:standard"] && readings.pace.isEmpty)
        // Another tool's answer doesn't bring back what was forgotten.
        publish(row("claude:app:one", 10, at: 310), to: &readings)
        publish(row("codex:standard", 52, at: 600), to: &readings)
        #expect(pace(readings, "codex:standard") == .unknown)
    }

    @Test func aDemoShowsItsRowsAsTheyAre() {
        let rows = [row("codex:standard", 40, at: 0), row("claude:cli", 10, at: 0)]
        let demo = UsageReadings(showing: rows, installations: installed(.codex))
        #expect(demo.usages == rows && demo.installations == installed(.codex) && demo.pace.isEmpty)
    }
}

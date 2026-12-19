import Foundation
import Testing
@testable import SwitcherCore
@testable import VendorDrift

@Suite("Live Antigravity check")
struct LiveAntigravityCheckTests {
    let rig = DriftRig()
    private let check = "Antigravity `usage --json` (live)"

    private static let sampleJSON = #"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.0124,"reset_time":"2026-12-26T12:00:00Z"},{"id":"gemini-5h","window":"5h","remaining_fraction":0.9472}]}]}}}"#

    private func report(
        cliResult: UsageProcessResult,
        helpResult: UsageProcessResult = UsageProcessResult(lines: [], outcome: .exited(0)),
        screenResult: AntigravityScreenResult = AntigravityScreenResult(state: .failed(.timeout), windows: [])
    ) -> (DriftReport, StubAntigravityScreen, URL, FakeRunner) {
        let agy = rig.cli("agy", containing: StringContracts.antigravity)
        let screen = StubAntigravityScreen(screenResult)
        let runner = FakeRunner { request in
            if request.arguments == AntigravityUsageCLI.arguments { return cliResult }
            if request.arguments == AntigravityUsageCLI.helpArguments { return helpResult }
            return UsageProcessResult(lines: [], outcome: .failedToStart)
        }
        return (rig.run(runner, antigravity: screen).report(), screen, agy, runner)
    }

    @Test("`agy usage --json` is read by the app's own collector without touching credentials or PTY")
    func readsUsageJSON() throws {
        let (report, screen, agy, runner) = report(
            cliResult: UsageProcessResult(lines: [Self.sampleJSON], outcome: .exited(0))
        )
        let live = try #require(report.findings.first { $0.check == check })
        #expect(live.section == .live)
        #expect(live.status == .ok)
        #expect(live.summary == "The app read 2 usage windows.")
        #expect(live.details == ["`weekly limit (…)`", "`session limit (…)`"])
        #expect(runner.requests.map(\.executable) == [agy])
        #expect(runner.requests.map(\.arguments) == [AntigravityUsageCLI.arguments])
        #expect(screen.executables.isEmpty)
        #expect(!text(of: live).contains("Gemini"))
        #expect(!text(of: live).contains("98"))
    }

    @Test("unparseable `agy usage --json` output is drift")
    func unreadableJSONIsDrift() throws {
        let (report, _, _, _) = report(
            cliResult: UsageProcessResult(lines: [#"{"status":"SUCCESS","command":{"name":"usage","data":{}}}"#],
                                          outcome: .exited(0))
        )
        let live = try #require(report.findings.first { $0.check == check })
        #expect(live.status == .drift)
        #expect(report.hasDrift)
    }

    @Test("signed-out agy is skipped, not drift")
    func signedOutIsSkipped() throws {
        let (report, _, _, _) = report(
            cliResult: UsageProcessResult(lines: [], outcome: .exited(1), stderrState: .unavailable(.noSignIn))
        )
        let live = try #require(report.findings.first { $0.check == check })
        #expect(live.status == .skipped)
        #expect(!report.hasDrift)
    }

    @Test("legacy agy without `usage` subcommand falls back to screen reader")
    func legacyFallbackToScreen() throws {
        let windows = [
            UsageWindow(scope: "Gemini Models", durationMinutes: 10_080, usedPercent: 12, resetsAt: nil),
        ]
        let (report, screen, agy, _) = report(
            cliResult: UsageProcessResult(lines: [], outcome: .exited(2)),
            helpResult: UsageProcessResult(lines: [], outcome: .exited(2)),
            screenResult: AntigravityScreenResult(state: .ok, windows: windows)
        )
        let live = try #require(report.findings.first { $0.check == check })
        #expect(live.status == .ok)
        #expect(live.summary == "The app read 1 usage window.")
        #expect(screen.executables == [agy])
    }

    @Test("legacy agy folder-trust prompt is look, not drift")
    func legacyTrustPromptIsLookNotDrift() throws {
        let (report, screen, agy, _) = report(
            cliResult: UsageProcessResult(lines: [], outcome: .exited(2)),
            helpResult: UsageProcessResult(lines: [], outcome: .exited(2)),
            screenResult: AntigravityScreenResult(state: .unavailable(.schemaChanged),
                                                  windows: [], stoppedAtTrustPrompt: true)
        )
        let live = try #require(report.findings.first { $0.check == check })
        #expect(live.status == .attention)
        #expect(!report.hasDrift)
        #expect(screen.executables == [agy])
    }

    @Test("unsettled runs are marked look, not drift",
          arguments: [UsageProcessResult.Outcome.timedOut, .cancelled, .failedToStart])
    func unsettledRunIsLook(_ outcome: UsageProcessResult.Outcome) throws {
        let (report, _, _, _) = report(
            cliResult: UsageProcessResult(lines: [], outcome: outcome)
        )
        let live = try #require(report.findings.first { $0.check == check })
        #expect(live.status == .attention)
        #expect(!report.hasDrift)
    }

    @Test("without agy there is no live check")
    func noCLI() {
        let screen = StubAntigravityScreen(AntigravityScreenResult(state: .ok, windows: []))
        let report = rig.run(FakeRunner { _ in UsageProcessResult(lines: [], outcome: .exited(0)) },
                             antigravity: screen).report()
        #expect(!report.findings.contains { $0.check == check })
        #expect(screen.executables.isEmpty)
    }
}

import Foundation
import Testing
@testable import SwitcherCore
@testable import VendorDrift

@Suite("Live Antigravity check")
struct LiveAntigravityCheckTests {
    let rig = DriftRig()
    private let check = "Antigravity `/usage` screen (live)"

    private func report(_ result: AntigravityScreenResult) -> (DriftReport, StubAntigravityScreen, URL, FakeRunner) {
        let agy = rig.cli("agy", containing: StringContracts.antigravity)
        let screen = StubAntigravityScreen(result)
        let runner = FakeRunner { _ in UsageProcessResult(lines: [], outcome: .exited(0)) }
        return (rig.run(runner, antigravity: screen).report(), screen, agy, runner)
    }

    @Test("the `/usage` screen is read by the app's own reader, from the agy the app finds")
    func readsTheScreen() throws {
        let windows = [
            UsageWindow(scope: "Gemini Models", durationMinutes: 10_080, usedPercent: 98.76, resetsAt: nil),
            UsageWindow(scope: "Gemini Models", durationMinutes: 300, usedPercent: 5.28, resetsAt: nil),
        ]
        let (report, screen, agy, runner) = report(AntigravityScreenResult(state: .ok, windows: windows))
        let live = try #require(report.findings.first { $0.check == check })
        #expect(live.section == .live)
        #expect(live.status == .ok)
        #expect(live.summary == "The app read 2 usage windows.")
        #expect(live.details == ["`weekly limit (…)`", "`session limit (…)`"])
        #expect(screen.executables == [agy])
        // Nothing else is started: the screen is the only read, and no credential is opened.
        #expect(runner.requests.isEmpty)
        #expect(!text(of: live).contains("Gemini"))
        #expect(!text(of: live).contains("98"))
    }

    @Test("a screen the app can't get through is drift: the app shows the row as changed too")
    func unreadableScreenIsDrift() throws {
        let (report, _, _, _) = report(AntigravityScreenResult(state: .unavailable(.schemaChanged), windows: []))
        let live = try #require(report.findings.first { $0.check == check })
        #expect(live.status == .drift)
        #expect(report.hasDrift)
    }

    @Test("agy waiting on its folder-trust question is look, not drift: nothing about agy changed")
    func trustQuestionIsLook() throws {
        let result = AntigravityScreenResult(state: .unavailable(.schemaChanged), windows: [],
                                             stoppedAtTrustPrompt: true)
        let (report, _, _, _) = report(result)
        let live = try #require(report.findings.first { $0.check == check })
        #expect(live.status == .attention)
        #expect(live.summary.contains("trust"))
        #expect(!report.hasDrift)
    }

    @Test("a read that settles nothing is marked look, not drift",
          arguments: [UsageState.failed(.timeout), .failed(.network), .failed(.refused)])
    func unsettledReadIsLook(_ state: UsageState) throws {
        let (report, _, _, _) = report(AntigravityScreenResult(state: state, windows: []))
        let live = try #require(report.findings.first { $0.check == check })
        #expect(live.status == .attention)
        #expect(!report.hasDrift)
    }

    @Test("without agy there is no screen to read")
    func noCLI() {
        let screen = StubAntigravityScreen(AntigravityScreenResult(state: .ok, windows: []))
        let report = rig.run(FakeRunner { _ in UsageProcessResult(lines: [], outcome: .exited(0)) },
                             antigravity: screen).report()
        #expect(!report.findings.contains { $0.check == check })
        #expect(screen.executables.isEmpty)
    }
}

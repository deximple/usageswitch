import Foundation
import SwitcherCore

extension DriftRun {
    // MARK: - Antigravity

    /// Reads Antigravity quota with the app's own collector (`agy usage --json`, falling back to
    /// the `/usage` screen on older `agy` binaries). `agy` answers from its own sign-in; this tool
    /// opens no credential. Group names and numbers stay out of the report.
    func antigravityUsage(_ agy: URL) -> DriftFinding {
        let check = "Antigravity `usage --json` (live)"
        func finding(_ status: DriftStatus, _ summary: String, details: [String] = []) -> DriftFinding {
            DriftFinding(.live, check, status, summary, details: details)
        }
        let collector = AntigravityUsageCollector(
            enabled: true,
            runner: runner,
            screen: antigravityScreen,
            home: home,
            agy: agy,
            now: now
        )
        guard let diagnostic = collector.collectWithDiagnostic() else {
            return finding(.attention, "The read ended without an answer the app can use.")
        }
        if diagnostic.stoppedAtTrustPrompt {
            let summary = "agy stopped to ask whether to trust the home folder — "
                + "the quota screen wasn't reached (run agy once interactively to answer it)."
            return finding(.attention, summary)
        }
        let reading = diagnostic.reading
        switch reading.state {
        case .ok where !reading.windows.isEmpty:
            let count: String = Self.count(reading.windows.count, "usage window")
            return finding(.ok, "The app read \(count).", details: reading.windows.map(Self.described))
        case .ok, .unavailable(.schemaChanged):
            let summary = "The app could not parse `agy usage --json` (or the legacy `/usage` screen): "
                + "the JSON shape or bucket fields are not what the app reads."
            return finding(.drift, summary)
        case .unavailable(.noSignIn), .unavailable(.signInExpired), .notReporting:
            return finding(.skipped, "agy is not signed in to an account that reports quota.")
        case .failed(.timeout):
            return finding(.attention, "agy did not answer within the app's limits.")
        case .failed(.network), .failed(.cliFailedToStart):
            return finding(.attention, "The CLI could not reach the service or could not be started.")
        case .failed(.rateLimited):
            return finding(.attention, "agy reported rate limiting.")
        case .failed(.refused):
            return finding(.attention, "The read was refused or cancelled.")
        default:
            return finding(.attention, "The read ended without an answer the app can use.")
        }
    }
}

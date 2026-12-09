import Foundation
import SwitcherCore

extension DriftRun {
    // MARK: - Antigravity

    /// Reads agy's `/usage` screen with the app's own reader, as the app does before it touches the
    /// quota API. agy answers from its own sign-in; this tool opens no credential. Group names and
    /// numbers stay out of the report.
    func antigravityUsageScreen(_ agy: URL) -> DriftFinding {
        let check = "Antigravity `/usage` screen (live)"
        let result: AntigravityScreenResult = antigravityScreen.read(executable: agy, now: now())
        func finding(_ status: DriftStatus, _ summary: String, details: [String] = []) -> DriftFinding {
            DriftFinding(.live, check, status, summary, details: details)
        }
        if result.stoppedAtTrustPrompt {
            let summary = "agy is asking whether to trust your home folder, so `/usage` was not typed. "
                + "UsageSwitch never answers it; answering it once in agy lets the screen be read."
            return finding(.attention, summary)
        }
        switch result.state {
        case .ok where !result.windows.isEmpty:
            let count: String = Self.count(result.windows.count, "usage window")
            return finding(.ok, "The app read \(count).", details: result.windows.map(Self.described))
        case .ok, .unavailable(.schemaChanged):
            let summary = "The app could not get through the screen: the prompt, the command menu or the "
                + "`Models & Quota` screen is not what it reads, or agy stopped at a screen of its own, "
                + "such as a sign-in. The app shows the row as changed too, and falls back to the quota "
                + "API, which this tool does not check."
            return finding(.drift, summary)
        case .failed(.timeout):
            return finding(.attention, "The quota screen did not settle within the app's limits.")
        case .failed(.network):
            return finding(.attention, "The CLI was found but could not be started.")
        case .failed(.refused):
            return finding(.attention, "The read was cancelled.")
        default:
            return finding(.attention, "The read ended without an answer the app can use.")
        }
    }
}

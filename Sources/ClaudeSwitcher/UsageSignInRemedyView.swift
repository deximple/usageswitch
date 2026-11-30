import AppKit
import SwiftUI
import SwitcherCore

/// The step to take before a reading can come back (`UsageSignInRemedy`): the fact, what to do,
/// the command, and the button that carries it out — Terminal opens and runs the tool's own
/// sign-in command there. The command can be copied instead, and a refresh stands beside it.
struct UsageSignInRemedyView: View {
    let remedy: UsageSignInRemedy
    let provider: UsageProvider
    /// Whose sign-in this is, for VoiceOver: the buttons are named with it.
    let subject: String
    @ObservedObject var usage: UsageModel
    @State private var copied = false
    /// The sign-in was started from here: the reading is asked for again when the user comes back.
    @State private var started = false
    @State private var couldNotOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: Theme.gapTight) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    // The marker a row that must be signed in again carries everywhere in the app.
                    Image(systemName: StatusMarker.attention.symbol)
                        .font(Theme.small).foregroundStyle(Theme.marker(.attention))
                        .accessibilityHidden(true)
                    Text(remedy.title).font(Theme.body.weight(.semibold)).foregroundStyle(Theme.ink)
                }
                Text(wrapping: remedy.instruction).font(Theme.small).foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            // The command on a ground of its own, whole: a long one (a profile's path) wraps.
            Text(remedy.command)
                .font(Theme.mono).foregroundStyle(Theme.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.chipWell, in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
            if let note = remedy.note {
                Text(wrapping: note).font(Theme.small).foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                // The one thing to do here, so the one filled button.
                Button(L10n.t(.usageRemedySignInRun)) { signIn() }
                    .buttonStyle(ActionButtonStyle(small: true))
                    .accessibilityLabel(Text("\(subject), \(L10n.t(.usageRemedySignInRun))"))
                Button(copied ? L10n.t(.usageProfileSignInCopied) : L10n.t(.usageProfileSignInCopy)) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(remedy.command, forType: .string)
                    copied = true
                    AccessibilityNotification.Announcement(L10n.t(.usageProfileSignInCopied)).post()
                }
                .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false, small: true))
                .accessibilityLabel(Text("\(subject), \(L10n.t(.usageProfileSignInCopy))"))
                Button(usage.isRefreshing ? L10n.t(.usageRefreshing) : L10n.t(.uiRefresh)) {
                    usage.requestRefresh()
                }
                .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false, small: true))
                .disabled(usage.isRefreshing)
                .accessibilityLabel(Text("\(subject), \(L10n.t(.uiRefresh))"))
            }
            if couldNotOpen {
                UsageNote(text: L10n.t(.usageRemedySignInRunFailed), tone: .failure)
            }
        }
        .onChange(of: remedy.command) { _, _ in
            copied = false
            couldNotOpen = false
        }
        // Back from Terminal and the browser: read again, without being asked.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if started { usage.requestRefresh() }
        }
    }

    private func signIn() {
        // Demo screens start nothing.
        guard !usage.isDemo else { return }
        couldNotOpen = !SignInTerminal.run(command: remedy.command, provider: provider)
        started = !couldNotOpen
    }
}

/// Opens Terminal on a tool's own sign-in command (`SignInScript`). The one place the app starts
/// a program for a sign-in: from its button only, Terminal only, that script only. What the
/// command prints is the user's to read; the app reads none of it.
@MainActor
enum SignInTerminal {
    private static let terminalBundleID = "com.apple.Terminal"

    /// False when the script could not be written or Terminal is not there.
    static func run(command: String, provider: UsageProvider) -> Bool {
        let env = SwitcherEnvironment.live()
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: terminalBundleID),
              let script = try? SignInScript.write(command: command, provider: provider, env: env, fs: SafeFS(env: env))
        else { return false }
        NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
        return true
    }
}

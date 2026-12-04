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
    /// When the sign-in was started from here: the reading is asked for again when the user
    /// comes back, while that is recent (`UsageSignInRemedy.rereadsOnReturn`).
    @State private var startedAt: Date?
    /// The command Terminal is being opened on, until it answers.
    @State private var opening: String?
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
        // The step has come to show another sign-in: what was done about the one before is not its.
        .onChange(of: remedy.command) { _, _ in
            copied = false
            couldNotOpen = false
            startedAt = nil
            opening = nil
        }
        // Back from Terminal and the browser: read again, without being asked.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if UsageSignInRemedy.rereadsOnReturn(startedAt: startedAt, now: Date()) { usage.requestRefresh() }
        }
    }

    private func signIn() {
        // Demo screens start nothing.
        guard !usage.isDemo else { return }
        // One at a time: a second click while Terminal is being opened starts nothing more.
        guard opening == nil else { return }
        let command = remedy.command
        opening = command
        Task {
            // What runs is the command as shown, made to mean what the app's reading means:
            // the CLI the app found for this tool, signing in where the reading looks.
            let cli = usage.installations.first { $0.provider == provider }?.cli
            let line = remedy.runLine(cli: cli, environment: ProcessInfo.processInfo.environment)
            let opened = await SignInTerminal.run(command: line, cli: cli, provider: provider)
            // The answer is about the sign-in that was clicked. The step may show another by now:
            // its state says so (this task's copy of the view still has the `remedy` it was made with).
            guard opening == command else { return }
            opening = nil
            couldNotOpen = !opened
            startedAt = opened ? Date() : nil
        }
    }
}

/// Opens Terminal on a tool's own sign-in command (`SignInScript`). The one place the app starts
/// a program for a sign-in: from its button only, Terminal only, that script only. What the
/// command prints is the user's to read; the app reads none of it.
@MainActor
enum SignInTerminal {
    private static let terminalBundleID = "com.apple.Terminal"

    /// False when the script could not be written, Terminal is not there, or it would not open
    /// the script — which is then removed: it will not run, so it will not remove itself. The
    /// CLI the command runs is given its own folders in front of Terminal's PATH, and its
    /// reading's after (`UsageSignInRemedy.searchPath`).
    static func run(command: String, cli: URL?, provider: UsageProvider) async -> Bool {
        let env = SwitcherEnvironment.live()
        let fs = SafeFS(env: env)
        let searchPath = UsageSignInRemedy.searchPath(cli: cli, home: env.home)
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: terminalBundleID),
              let script = try? SignInScript.write(command: command, searchPath: searchPath, provider: provider,
                                                   env: env, fs: fs)
        else { return false }
        let opened = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                done.resume(returning: error == nil)
            }
        }
        if !opened { SignInScript.discard(provider: provider, env: env, fs: fs) }
        return opened
    }
}

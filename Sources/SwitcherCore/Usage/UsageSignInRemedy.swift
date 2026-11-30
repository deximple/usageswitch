import Foundation

/// A reading that will not come back until the user signs in again with the tool's own command.
/// The details show it as a step to take — the fact, what to do, the command — where a sentence
/// would have to be read and the command retyped. The step's button runs the command in Terminal
/// (`SignInScript`); the sign-in itself is the user's, in the tool's own flow.
public struct UsageSignInRemedy: Equatable, Sendable {
    /// The fact, in the words the list uses for this reading.
    public let title: String
    public let instruction: String
    /// The command as it is typed in Terminal.
    public let command: String
    /// Something to know while signing in, where the tool has it; nil for most.
    public let note: String?

    /// The step for a reading whose sign-in ran out or was refused by the service. Nil for every
    /// other state — nothing else is fixed by signing in again — and nil for an account that
    /// lives in a home or a profile of its own, which the bare command would not sign in: a Codex
    /// account is signed in from the Codex tab, a Claude profile with `claudeProfile(path:)`.
    public static func of(_ usage: AccountUsage) -> UsageSignInRemedy? {
        guard usage.provider != .codex, !usage.pinsAccountIdentity else { return nil }
        let title: L10nKey
        switch usage.state {
        case .unavailable(.signInExpired), .failed(.signInExpired): title = .usageRemedySignInExpired
        case .unavailable(.signInRejected), .failed(.signInRejected): title = .usageRemedySignInRejected
        default: return nil
        }
        // Cursor signs in two ways, and the one made with an API key runs out in about an hour:
        // said here, where the choice is made, it keeps the step from coming back every hour.
        let note = usage.provider == .cursor ? L10n.t(.usageRemedyCursorBrowser) : nil
        return UsageSignInRemedy(title: L10n.t(title), instruction: L10n.t(.usageRemedySignInBody),
                                 command: UsageText.cliCommand(usage.provider), note: note)
    }

    /// A saved Claude account whose linked CLI profile is signed out: the same step, with the
    /// profile in the command.
    public static func claudeProfile(path: String) -> UsageSignInRemedy {
        UsageSignInRemedy(title: L10n.t(.usageProfileSignInTitle), instruction: L10n.t(.usageProfileSignInBody),
                          command: ClaudeProfileSignInHint.command(profilePath: path), note: nil)
    }

    /// How long after the button a return to the app still asks for the reading again. A sign-in
    /// in Terminal and the browser takes a minute or two; one left unfinished is not asked
    /// about for the rest of the day.
    public static let rereadWindow: TimeInterval = 600

    /// Coming back to the app after the sign-in was started from here reads again, unasked —
    /// while that start is recent, and never when no sign-in was started.
    public static func rereadsOnReturn(startedAt: Date?, now: Date) -> Bool {
        guard let startedAt else { return false }
        return (0...rereadWindow).contains(now.timeIntervalSince(startedAt))
    }
}

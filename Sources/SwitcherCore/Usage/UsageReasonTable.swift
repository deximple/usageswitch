import Foundation

/// What each reason says about the numbers already on screen, and about asking again. One place and
/// no `default`: a new reason does not compile until it has its line here.
extension UsageProblem {
    public struct Rule: Equatable, Sendable {
        /// The last numbers stay current until they are ten minutes old: the reason says nothing about them.
        public var holdsValue = false
        /// After that they may stay, greyed, on a row known to be of the same sign-in.
        public var keepsLastValue = true
        /// Nothing usable came back — no answer, or trouble on the service's side — so asking again soon may work.
        public var worthAskingAgain = false
        /// Written quietly: a state to know about, not a read that went wrong.
        public var isQuiet = false
    }

    public var rule: Rule {
        switch self {
        case .timeout, .network, .serverError, .refused:
            Rule(holdsValue: true, worthAskingAgain: true)
        case .rateLimited, .credentialUnreadable, .schemaChanged, .cliFailedToStart:
            Rule(holdsValue: true)
        case .signInExpired, .signInRejected:
            Rule()
        case .noSignIn, .cliMissing, .managed:
            Rule(isQuiet: true)
        case .accountMismatch:
            Rule(keepsLastValue: false)
        case .profileInvalid, .connectionRequired, .notEligible:
            Rule(keepsLastValue: false, isQuiet: true)
        }
    }
}

extension UsageState {
    /// A read that got no answer it could use: none at all, or a service in trouble. `.unavailable(.refused)`
    /// is not one: a hook or a model turn may have run, and asking again would run it again.
    public var gotNoAnswer: Bool {
        guard case .failed(let problem) = self else { return false }
        return problem.rule.worthAskingAgain
    }

    /// Written at full strength: a read that went wrong.
    public var readsAsFailure: Bool {
        switch self {
        case .ok, .notReporting: false
        case .unavailable(let problem), .failed(let problem): !problem.rule.isQuiet
        }
    }
}

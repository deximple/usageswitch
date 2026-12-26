import Foundation
import Testing
@testable import SwitcherCore

@Suite("What each reason means")
struct UsageReasonTableTests {
    typealias Rule = UsageProblem.Rule

    @Test("every reason has its line, and this is it")
    func everyReasonHasItsLine() {
        let table: [UsageProblem: Rule] = [
            .timeout: Rule(holdsValue: true, worthAskingAgain: true),
            .network: Rule(holdsValue: true, worthAskingAgain: true),
            .serverError: Rule(holdsValue: true, worthAskingAgain: true),
            .refused: Rule(holdsValue: true, worthAskingAgain: true),
            .rateLimited: Rule(holdsValue: true),
            .credentialUnreadable: Rule(holdsValue: true),
            .schemaChanged: Rule(holdsValue: true),
            .cliFailedToStart: Rule(holdsValue: true),
            .signInExpired: Rule(),
            .signInRejected: Rule(),
            .noSignIn: Rule(isQuiet: true),
            .cliMissing: Rule(isQuiet: true),
            .managed: Rule(isQuiet: true),
            .accountMismatch: Rule(keepsLastValue: false),
            .profileInvalid: Rule(keepsLastValue: false, isQuiet: true),
            .connectionRequired: Rule(keepsLastValue: false, isQuiet: true),
            .notEligible: Rule(keepsLastValue: false, isQuiet: true),
        ]
        #expect(UsageProblem.allCases.count == 17 && table.count == 17)
        for problem in UsageProblem.allCases { #expect(problem.rule == table[problem], "\(problem)") }
    }

    @Test("every reason is said for every tool, with nothing left to fill in")
    func everyReasonIsSaid() {
        for problem in UsageProblem.allCases {
            for provider in UsageProvider.allCases {
                let text = UsageText.problem(problem, provider: provider)
                #expect(!text.isEmpty && !text.contains("%@") && !text.hasPrefix("usage.reason"), "\(problem) \(provider)")
            }
        }
        #expect(UsageText.problem(.serverError, provider: .gemini) == L10n.t(.usageReasonServerError))
        #expect(UsageText.problem(.credentialUnreadable, provider: .gemini)
            == L10n.t(.usageReasonCredentialUnreadable, UsageText.providerName(.gemini)))
    }

    @Test("no answer, a server error, a changed format and a sign-in that can't be read are told apart in every language",
          arguments: AppLanguage.allCases)
    func eachHasItsOwnSentence(language: AppLanguage) {
        let keys: [L10nKey] = [.usageReasonNetwork, .usageReasonServerError, .usageReasonSchemaChanged,
                               .usageReasonTimeout, .usageReasonNoSignIn, .usageReasonCredentialUnreadable]
        let said = keys.compactMap { L10n.table(for: language)[$0] }
        #expect(said.count == keys.count && Set(said).count == keys.count)
    }

    @Test("only a failed read got no answer: a refused run that ended on its own is not asked again")
    func onlyAFailedStateIsNoAnswer() {
        #expect(UsageState.failed(.refused).gotNoAnswer)
        for state in [UsageState.unavailable(.refused), .ok, .notReporting, .failed(.rateLimited), .failed(.credentialUnreadable)] {
            #expect(!state.gotNoAnswer, "\(state)")
        }
    }

    @Test("a changed format reads as a failure in the list, a missing sign-in quietly",
          arguments: [(UsageState.unavailable(.schemaChanged), true), (.unavailable(.refused), true),
                      (.unavailable(.signInExpired), true), (.failed(.network), true),
                      (.unavailable(.noSignIn), false), (.unavailable(.notEligible), false), (.notReporting, false)])
    func aChangedFormatReadsAsAFailure(state: UsageState, failure: Bool) throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let usage = AccountUsage(id: "grok:current", provider: .grok, accountRef: "current", label: "Grok", plan: nil,
                                 windows: [], state: state, readAt: now, toolVersion: nil)
        let board = UsageBoard(
            accounts: [UsageAccountPresentation(usage: usage, name: "Grok", email: nil, environment: .cli,
                                                login: .unknown, badgeActive: false, owner: nil)],
            readings: [usage], refreshing: false, boundClaudeAccountIDs: [], codexInstalled: false,
            enabledProviders: Set(UsageProvider.allCases), showEmails: false, now: now)
        let text = try #require(UsageText.reason(state, provider: .grok))
        #expect(board.providers.first?.accounts.first?.closing == .note(text, failure: failure))
    }
}

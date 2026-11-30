import Foundation
import Testing
@testable import SwitcherCore

/// What the screen keeps of a running switch, and the way out of a quit that will not finish.
@Suite("Switch progress: each step once, and the user's force quit")
struct SwitchProgressTests {
    // MARK: - Each step once

    /// A wait says how long it has lasted again and again. On screen it stays one line whose
    /// figure moves: said again, a step replaces its earlier saying.
    @Test func aWaitSaidAgainStaysOneLine() {
        var steps: [SwitchStep] = []
        for step: SwitchStep in [.preflight, .quittingClaude, .waitingForClaudeDialog(seconds: 3),
                                 .waitingForClaudeDialog(seconds: 3), .waitingForClaudeDialog(seconds: 4),
                                 .waitingForClaudeDialog(seconds: 27), .capturingOutgoing] {
            steps = SwitchProgress.noting(step, in: steps)
        }
        #expect(steps == [.preflight, .quittingClaude, .waitingForClaudeDialog(seconds: 27), .capturingOutgoing])
    }

    /// The two waits are different steps, and a step that comes back after another is a new line.
    @Test func differentStepsEachGetALine() {
        var steps: [SwitchStep] = []
        for step: SwitchStep in [.quittingClaude, .waitingForClaudeQuit(seconds: 9), .waitingForClaudeQuit(seconds: 12),
                                 .waitingForClaudeDialog(seconds: 13), .waitingForClaudeQuit(seconds: 14),
                                 .rollingBack, .quittingClaude] {
            steps = SwitchProgress.noting(step, in: steps)
        }
        #expect(steps == [.quittingClaude, .waitingForClaudeQuit(seconds: 12), .waitingForClaudeDialog(seconds: 13),
                          .waitingForClaudeQuit(seconds: 14), .rollingBack, .quittingClaude])
    }

    /// The way out is offered only while Claude is being waited for, and only once the wait has
    /// lasted: not at the first second, and never during a step that is not a wait for Claude.
    @Test func forceQuitIsOfferedOnlyDuringALongWaitForClaude() {
        #expect(!SwitchStep.waitingForClaudeDialog(seconds: 9).offersForceQuit)
        #expect(SwitchStep.waitingForClaudeDialog(seconds: 10).offersForceQuit)
        #expect(SwitchStep.waitingForClaudeQuit(seconds: 45).offersForceQuit)
        #expect(!SwitchStep.waitingForClaudeQuit(seconds: 9).offersForceQuit)
        for step: SwitchStep in [.preflight, .suspendingRelaunchers, .quittingClaude, .capturingOutgoing, .backingUp,
                                 .swapping, .launching, .verifying, .rollingBack, .restoringRelaunchers, .done] {
            #expect(!step.offersForceQuit, "\(step)")
        }
        #expect(SwitchStep.waitingForClaudeQuit(seconds: 12).title.contains("12"))
    }

    // MARK: - The engine

    /// Claude refuses to quit and the user chooses to end it: the switch goes on. The sign-in that
    /// was live is not saved from files Claude did not close itself — it is kept aside instead —
    /// and the user's choice is carried out once.
    @Test func aRefusedQuitGoesOnWhenTheUserForcesIt() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        rig.world.update { state in
            state.quitMode = .veto(allowAfter: nil)
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(30)) { _, _ in rig.switcher.forceQuitNow() }
        }
        let log = StepLog()
        let result = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false, progress: log.append)
        #expect(result.outcome == "switched")
        #expect(log.sawDialogWait)
        #expect(rig.world.read { $0.forceQuits } == 1)
        #expect(rig.world.read { $0.sigterms } == 0)
        #expect(!result.recapturedOutgoing)
        #expect(result.displacedPrevious != nil)
        #expect(FakeWorld.liveIdentity(rig.env)?.account == FakeIdentity.b.account)
        #expect(rig.world.isAgentLoaded(AgentFixture.keepaliveLabel))
        #expect(!rig.switcher.isLocked())
    }

    /// A Claude that does not answer at all — no dialog, no quit — is waited for out loud, and
    /// can be ended the same way.
    @Test func aQuitThatDoesNotAnswerSaysSoAndCanBeForced() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        rig.world.update { state in
            state.quitMode = .ignore
            state.sigtermQuits = false
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(40)) { _, _ in rig.switcher.forceQuitNow() }
        }
        let log = StepLog()
        let result = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false, progress: log.append)
        #expect(result.outcome == "switched")
        #expect(log.steps.contains { if case .waitingForClaudeQuit = $0 { true } else { false } })
        #expect(rig.world.read { $0.forceQuits } == 1)
    }

    /// The app never ends Claude on its own: without the user's choice a refused quit is waited
    /// out and nothing is changed, as before.
    @Test func withoutTheUsersChoiceNothingIsForced() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        rig.world.update { $0.quitMode = .veto(allowAfter: nil) }
        let err = switcherError { _ = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false) }
        guard case .quitVetoed = err else { Issue.record("expected quitVetoed, got \(String(describing: err))"); return }
        #expect(rig.world.read { $0.forceQuits } == 0)
    }

    /// A choice made before a quit began is not taken, and does not carry into it.
    @Test func anEarlierChoiceDoesNotEndTheNextQuit() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        #expect(!rig.switcher.forceQuitNow())
        #expect(!rig.switcher.requestForceQuit(wait: 0))
        let result = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false)
        #expect(result.outcome == "switched")
        #expect(rig.world.read { $0.forceQuits } == 0)
        #expect(result.recapturedOutgoing)
    }

    /// An ordinary quit says nothing about waiting: the steps are the ones they always were.
    @Test func anOrdinaryQuitReportsNoWait() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        let log = StepLog()
        _ = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false, progress: log.append)
        #expect(!log.steps.contains { if case .waitingForClaudeQuit = $0 { true } else { false } })
        #expect(!log.sawDialogWait)
    }

    /// A wait is reported once a second, not once a poll.
    @Test func aWaitIsReportedOncePerSecond() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        rig.world.update { $0.quitMode = .veto(allowAfter: 20) }
        let log = StepLog()
        _ = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false, progress: log.append)
        let seconds = log.steps.compactMap { step -> Int? in
            if case .waitingForClaudeDialog(let s) = step { return s }
            return nil
        }
        #expect(!seconds.isEmpty)
        #expect(seconds == Array(Set(seconds)).sorted())
    }

    // MARK: - On screen

    private func source(_ name: String) throws -> String {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ClaudeSwitcher")
        return try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    }

    /// The model keeps each step once, by Core's rule, and the window shows a run on one line
    /// with its steps folded: a new run starts folded again.
    @Test func theWindowShowsARunOnOneLine() throws {
        #expect(try source("SwitcherModel.swift").contains("self.steps = SwitchProgress.noting(step, in: self.steps)"))
        let views = try source("Views.swift")
        #expect(views.contains("SwitchProgressView(steps: model.steps, working: model.isBusy,"))
        #expect(views.contains("if expanded {\n                StepsView(steps: steps, working: working)"))
        #expect(views.contains(".onChange(of: model.isBusy) { _, busy in if busy { showsSteps = false } }"))
    }

    /// Ending Claude is the user's choice and nobody else's: it is asked about first with Cancel
    /// as the default answer, offered for a switch only and once per wait (`ForceQuitTests`), and
    /// demo screens start nothing.
    @Test func forceQuitIsAskedAboutAndNeverChosenByTheApp() throws {
        let model = try source("SwitcherModel.swift")
        #expect(model.contains("guard offersForceQuit, !isDemo else { return }"))
        #expect(model.contains("alert.addButton(withTitle: L10n.t(.uiCancel))   // first = default (Cancel)"))
        #expect(model.contains("guard alert.runModal() == .alertSecondButtonReturn, offersForceQuit else { return }"))
        #expect(model.components(separatedBy: "switcher.requestForceQuit(").count == 2)
        #expect(model.contains("if case .switchTo = kind { forceQuitAllowed = true } else { forceQuitAllowed = false }"))
        #expect(model.contains("isBusy && forceQuitAllowed && !forceQuitChosen && steps.last?.offersForceQuit == true"))
    }

    /// The question says what is lost, in every language: unsaved work, running Code sessions,
    /// and that the sign-in in use is not saved again.
    @Test(arguments: AppLanguage.allCases)
    func theQuestionSaysWhatIsLost(language: AppLanguage) {
        let body = L10n.string(.uiForceQuitBody, language: language)
        #expect(body.contains("Code"))
        #expect(body.count > 80, "\(language.rawValue)")
        #expect(!L10n.string(.uiForceQuitTitle, language: language).isEmpty)
        #expect(L10n.string(.stepWaitingForClaudeQuit, language: language, [12]).contains("12"))
    }
}

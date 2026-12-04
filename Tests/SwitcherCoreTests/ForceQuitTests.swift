import Foundation
import Testing
@testable import SwitcherCore

/// What a scheduled event in the fake world saw or was answered.
private final class Noted<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value?
    var value: Value? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

/// The user's way out of a quit that will not finish: when it is open, whom it reaches, how what
/// Claude left running is ended, and what is said when even that does not finish.
@Suite("Force quit: one wait's choice, carried out carefully")
struct ForceQuitTests {
    private func isWait(_ step: SwitchStep) -> Bool {
        switch step {
        case .waitingForClaudeQuit, .waitingForClaudeDialog: true
        default: false
        }
    }

    // MARK: - When the way out is open

    /// The way out opens when a wait has lasted long enough to be offered. A choice that arrives
    /// in a wait's first seconds is not taken: the quit goes on as an ordinary one.
    @Test func aChoiceMadeBeforeTheWayOutIsOfferedIsNotTaken() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        let taken = Noted<Bool>()
        rig.world.update { state in
            state.quitMode = .veto(allowAfter: 20)
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(5)) { _, _ in taken.value = rig.switcher.forceQuitNow() }
        }
        let result = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false)
        #expect(result.outcome == "switched")
        #expect(taken.value == false)
        #expect(rig.world.read { $0.forceQuits } == 0)
        #expect(result.recapturedOutgoing)
    }

    /// A wait that was said out loud is said to be over, and from then on takes no choice: the
    /// line on screen does not go on waiting, and a late answer ends nothing.
    @Test func aWaitThatEndedSaysSoAndTakesNoChoice() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        let taken = Noted<Bool>()
        rig.world.update { state in
            state.quitMode = .veto(allowAfter: 20)
            // Claude is gone at 22 s; the files are not touched before 25 s (the updater's quiet window).
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(23.5)) { _, _ in taken.value = rig.switcher.forceQuitNow() }
        }
        let log = StepLog()
        let result = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false, progress: log.append)
        #expect(result.outcome == "switched")
        let lastWait = try #require(log.steps.lastIndex(where: isWait))
        #expect(log.steps[lastWait + 1] == .claudeQuit)
        #expect(taken.value == false)
        #expect(rig.world.read { $0.forceQuits } == 0)
    }

    /// An ordinary quit says nothing about waiting, and so nothing about a wait being over.
    @Test func anOrdinaryQuitDoesNotSayAWaitEnded() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        let log = StepLog()
        _ = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false, progress: log.append)
        #expect(!log.steps.contains(.claudeQuit))
    }

    /// Claude's updater relaunches it after the first quit, and that Claude is quit in turn: a
    /// second wait, with its own way out. A choice that arrives in its first seconds — made, as
    /// far as the screen could tell, for the wait before — does not end the Claude that came after.
    @Test func aChoiceForOneWaitDoesNotEndTheClaudeThatCameAfter() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        let taken = Noted<Bool>()
        rig.world.update { state in
            state.quitMode = .veto(allowAfter: 20)
            state.shipItAfterNextQuit = (duration: 5, relaunchesClaude: true)
            // First Claude gone at 22 s, updater until 27 s, quiet until 30 s: the second quit starts then.
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(33)) { _, _ in taken.value = rig.switcher.forceQuitNow() }
        }
        let log = StepLog()
        let result = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false, progress: log.append)
        #expect(result.outcome == "switched")
        #expect(taken.value == false)
        #expect(rig.world.read { ($0.quitRequests, $0.forceQuits) } == (2, 0))
        // Each wait ended in its own words, so the screen can tell the two apart.
        #expect(log.steps.filter { $0 == .claudeQuit }.count == 2)
    }

    /// Claude quit by itself and something it started is still there: that is the same wait, said
    /// out loud the same way, and the way out stays open for it. What is left is ended; Claude
    /// itself was never forced, so its sign-in is saved as after any clean quit.
    @Test func theWayOutStaysOpenWhileWhatClaudeLeftIsWaitedFor() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        let mcp = try #require(rig.world.spawnLingeringMCP())
        let taken = Noted<Bool>()
        rig.world.update { state in
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(15)) { _, _ in taken.value = rig.switcher.forceQuitNow() }
        }
        let log = StepLog()
        let result = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false, progress: log.append)
        #expect(result.outcome == "switched")
        #expect(taken.value == true)
        #expect(log.steps.contains { $0.offersForceQuit })
        #expect(rig.world.read { $0.termedPIDs } == [mcp])
        #expect(rig.world.read { $0.killedPIDs }.isEmpty)
        #expect(result.recapturedOutgoing)
    }

    /// The question is left standing while Claude quits by itself, its updater starts it again,
    /// and that Claude is waited for long enough to be offered the way out too. A yes to the
    /// first question is an answer to the first wait: it does not end the Claude that came
    /// after, however open the second wait's own way out is.
    @Test func anAnswerToOneWaitsQuestionDoesNotEndTheNext() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        let asked = Noted<Int>()
        let second = Noted<Int>()
        let taken = Noted<Bool>()
        rig.world.update { state in
            state.quitMode = .veto(allowAfter: 20)
            state.shipItAfterNextQuit = (duration: 5, relaunchesClaude: true)
            // The first wait is offering its way out: the question is put, and left unanswered.
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(15)) { _, _ in asked.value = rig.switcher.forceQuitWait }
            // The second quit starts at 30 s and offers its own way out from 40 s.
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(45)) { _, _ in
                second.value = rig.switcher.forceQuitWait
                taken.value = asked.value.map { rig.switcher.requestForceQuit(wait: $0) }
            }
        }
        let result = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false)
        #expect(result.outcome == "switched")
        #expect(asked.value != nil)
        #expect(second.value != nil && second.value != asked.value)
        #expect(taken.value == false)
        #expect(rig.world.read { ($0.quitRequests, $0.forceQuits) } == (2, 0))
    }

    /// No wait is offering a way out before one has lasted, or after it has ended.
    @Test func thereIsAWaitToAnswerOnlyWhileOneIsOffered() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        let early = Noted<Bool>()
        let during = Noted<Bool>()
        #expect(rig.switcher.forceQuitWait == nil)
        rig.world.update { state in
            state.quitMode = .veto(allowAfter: 20)
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(5)) { _, _ in early.value = rig.switcher.forceQuitWait != nil }
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(15)) { _, _ in during.value = rig.switcher.forceQuitWait != nil }
        }
        _ = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false)
        #expect(early.value == false)
        #expect(during.value == true)
        #expect(rig.switcher.forceQuitWait == nil)
    }

    // MARK: - What a forced quit is not

    /// Claude ran its quit cleanup, said it was ready to quit, and did not go. Ended by force,
    /// it did not close its files itself whatever it had said: the sign-in that was live is not
    /// saved from them, and a copy saved earlier is not replaced.
    @Test func aClaudeEndedByForceIsNotSavedFromEvenIfItSaidItWasReady() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        rig.world.update { state in
            state.quitMode = .hangsAfterCleanup
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(30)) { _, _ in rig.switcher.forceQuitNow() }
        }
        let result = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false)
        #expect(result.outcome == "switched")
        #expect(rig.world.read { $0.forceQuits } == 1)
        #expect(!result.recapturedOutgoing)
        #expect(result.displacedPrevious != nil)
        #expect(rig.switcher.store.latest(for: FakeIdentity.a.identity) == nil)
    }

    // MARK: - Whom it reaches

    /// What Claude started while it was being waited for is part of it too: it is ended with the
    /// rest, and the sign-in is not touched while it is still there.
    @Test func whatClaudeStartedWhileItWasWaitedForIsEndedToo() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        let late = Noted<pid_t>()
        rig.world.update { state in
            state.quitMode = .veto(allowAfter: nil)
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(20)) { s, _ in
                late.value = FakeWorld.spawnLingeringMCP(&s, env: rig.env)
            }
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(30)) { _, _ in rig.switcher.forceQuitNow() }
        }
        let result = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false)
        #expect(result.outcome == "switched")
        let pid = try #require(late.value)
        #expect(rig.world.read { s in !s.procs.contains { $0.pid == pid } })
        #expect(rig.world.read { $0.termedPIDs } == [pid])
    }

    /// Claude quit by itself and a Code session it left is still running — and has started a
    /// server since. Ending what Claude left ends what that started too: the session's server
    /// does not go on running, unseen, while the sign-in is changed.
    @Test func whatASessionStartedWhileWaitedForIsEndedWithIt() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        let session = try #require(rig.world.spawnLingeringMCP())
        let server = Noted<pid_t>()
        rig.world.update { state in
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(10)) { s, _ in
                server.value = FakeWorld.spawnChild(&s, of: session)
            }
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(15)) { _, _ in rig.switcher.forceQuitNow() }
        }
        let result = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false)
        #expect(result.outcome == "switched")
        let started = try #require(server.value)
        #expect(Set(rig.world.read { $0.termedPIDs }) == [session, started])
        #expect(rig.world.read { s in !s.procs.contains { $0.pid == started || $0.pid == session } })
    }

    /// A Code session that was asked to end starts a server in the few seconds it is given. That
    /// server is Claude's too: it is asked to end as soon as it is seen and, when it does not go,
    /// ended with the rest. The switch does not go on with it running.
    @Test func whatASessionStartsAsItIsAskedToEndIsEndedWithIt() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        let main = try #require(rig.world.mainPID)
        let session = try #require(rig.world.spawnLingeringMCP())
        let server = Noted<pid_t>()
        rig.world.update { state in
            state.quitMode = .veto(allowAfter: nil)
            state.ignoresTerm = [session]
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(30)) { _, _ in rig.switcher.forceQuitNow() }
            // The session is asked to end at about 30 s and given a few seconds from then.
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(31.5)) { s, _ in
                let pid = FakeWorld.spawnChild(&s, of: session)
                s.ignoresTerm.insert(pid)
                server.value = pid
            }
        }
        let result = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false)
        #expect(result.outcome == "switched")
        let started = try #require(server.value)
        #expect(rig.world.read { $0.termedPIDs } == [session, started])
        #expect(rig.world.read { $0.killedPIDs } == [main, session, started])
        #expect(rig.world.read { s in !s.procs.contains { $0.pid == started } })
        // It is given its own few seconds from when it was asked, not what was left of the session's.
        let asked = try #require(rig.world.read { $0.termedAt[started] })
        let ended = try #require(rig.world.read { $0.killedAt[started] })
        #expect(ended.timeIntervalSince(asked) >= rig.switcher.options.forcedTreeGrace)
    }

    /// A server first seen on the very look at which the session's few seconds run out is asked
    /// to end, as the session was, before anything harder: one that goes when asked is never
    /// ended the hard way, and one that does not is given its own few seconds, then ended.
    @Test(arguments: [true, false])
    func whatIsFirstSeenAsTheOthersSecondsRunOutIsAskedFirst(goesWhenAsked: Bool) throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        let main = try #require(rig.world.mainPID)
        let session = try #require(rig.world.spawnLingeringMCP())
        let grace = rig.switcher.options.forcedTreeGrace
        rig.world.update { state in
            state.quitMode = .veto(allowAfter: nil)
            state.ignoresTerm = [session]
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(30)) { _, _ in rig.switcher.forceQuitNow() }
            // The look at which the session's seconds run out finds the server there.
            state.tableReadHook = { s in
                guard s.scratch["server"] == nil, let asked = s.termedAt[session],
                      s.now.timeIntervalSince(asked) >= grace else { return }
                let pid = FakeWorld.spawnChild(&s, of: session)
                if !goesWhenAsked { s.ignoresTerm.insert(pid) }
                s.scratch["server"] = Int(pid)
            }
        }
        let result = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false)
        #expect(result.outcome == "switched")
        let server = pid_t(try #require(rig.world.read { $0.scratch["server"] }))
        #expect(rig.world.read { $0.termedPIDs } == [session, server])
        #expect(rig.world.read { s in !s.procs.contains { $0.pid == server } })
        if goesWhenAsked {
            #expect(rig.world.read { $0.killedPIDs } == [main, session])
        } else {
            #expect(rig.world.read { $0.killedPIDs } == [main, session, server])
            let asked = try #require(rig.world.read { $0.termedAt[server] })
            let ended = try #require(rig.world.read { $0.killedAt[server] })
            #expect(ended.timeIntervalSince(asked) >= grace)
        }
    }

    /// The process that was snapshotted is the one with its pid and its start time. A pid that
    /// has gone to another program is not it, and is never signalled in its place.
    @Test func aPidThatWentToAnotherProgramIsNotTheSameProcess() {
        let start = Date(timeIntervalSince1970: 1_000)
        let claude = ProcInfo(pid: 700, ppid: 1, pgid: 700, comm: "Claude", path: "/a/Claude", startTime: start)
        let other = ProcInfo(pid: 700, ppid: 1, pgid: 700, comm: "make", path: "/usr/bin/make",
                             startTime: start.addingTimeInterval(90))
        #expect(ClaudeProcesses.isSame(claude, in: [claude]))
        #expect(!ClaudeProcesses.isSame(claude, in: [other]))
        #expect(!ClaudeProcesses.isSame(claude, in: []))
    }

    /// Claude quits by itself in the instant between the engine's last look and its signal, and
    /// its pid goes to another program. The fresh look right before the signal sees it: that
    /// program is not ended, and what it started is not taken for something Claude left.
    @Test func aPidReusedAtTheLastMomentIsLeftAlone() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        let main = try #require(rig.world.mainPID)
        let mainPath = rig.env.claudeMainExecutable.path
        rig.world.update { state in
            state.quitMode = .veto(allowAfter: nil)
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(30)) { s, _ in
                s.scratch["armed"] = 1
                rig.switcher.forceQuitNow()
            }
            state.tableReadHook = { s in
                guard s.scratch["armed"] == 1 else { return }
                s.scratch["reads", default: 0] += 1
                // First read after the choice: the wait's own look, Claude still there. Second: the fresh look.
                guard s.scratch["reads"] == 2 else { return }
                s.procs.removeAll { $0.pid == main || $0.ppid == main }
                s.procs.append(ProcInfo(pid: main, ppid: 1, pgid: main, comm: "make", path: "/usr/bin/make", startTime: s.now))
                s.procs.append(ProcInfo(pid: main + 9_000, ppid: main, pgid: main, comm: "cc", path: "/usr/bin/cc", startTime: s.now))
            }
        }
        _ = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false)
        #expect(rig.world.read { $0.scratch["reads"] ?? 0 } >= 2)
        #expect(rig.world.read { $0.killedPIDs }.isEmpty)
        #expect(rig.world.read { $0.termedPIDs }.isEmpty)
        #expect(rig.world.read { s in s.procs.contains { $0.pid == main && $0.path != mainPath } })
        #expect(rig.world.read { s in s.procs.contains { $0.pid == main + 9_000 } })
    }

    /// A process table that cannot be read shows nothing gone and nobody to ask. The read that
    /// fails right after Claude was ended does not pass for "everything has gone", and does not
    /// use up the asking: what Claude left is still asked first, on the next read.
    @Test func aTableThatCannotBeReadEndsNothingAndProvesNothing() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        let main = try #require(rig.world.mainPID)
        let mcp = try #require(rig.world.spawnLingeringMCP())
        rig.world.update { state in
            state.quitMode = .veto(allowAfter: nil)
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(30)) { _, _ in rig.switcher.forceQuitNow() }
            state.tableReadHook = { s in
                guard s.killedPIDs.contains(main) else { return }
                s.scratch["reads", default: 0] += 1
                // First read after Claude was ended: the wait sees it gone. Second: the look at what it left.
                s.tableUnreadable = s.scratch["reads"] == 2
            }
        }
        let result = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false)
        #expect(result.outcome == "switched")
        #expect(rig.world.read { $0.termedPIDs } == [mcp])
        #expect(rig.world.read { $0.killedPIDs } == [main])
        #expect(rig.world.read { s in !s.procs.contains { $0.pid == mcp } })
    }

    /// kill(2) reads 0 and the negative pids as whole groups of processes, and 1 is launchd: the
    /// force quit refuses them before it reaches kill. (Checked as a value and in the source — a
    /// test that called it with such a pid would end the test run, or more.)
    @Test func onlyAnOrdinaryProcessIsEverEnded() throws {
        for pid: pid_t in [-500, -1, 0, 1] { #expect(!SystemClaudeAppControl.isOrdinaryProcess(pid), "\(pid)") }
        for pid: pid_t in [2, 700, 99_999] { #expect(SystemClaudeAppControl.isOrdinaryProcess(pid), "\(pid)") }
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: folder.appendingPathComponent("Sources/SwitcherCore/ClaudeAppControl.swift"),
                                encoding: .utf8)
        #expect(source.contains("Self.isOrdinaryProcess(pid) && kill(pid, SIGKILL) == 0"))
        #expect(source.components(separatedBy: "SIGKILL").count == 3)   // the protocol's note, and that one line
    }

    // MARK: - How what Claude left running is ended

    /// Claude is ended without its leave, as the user chose. What it left running — a Code
    /// session, a server one started — is asked to end first, and one that goes when asked is
    /// never ended the hard way.
    @Test func whatClaudeLeftRunningIsAskedToEndFirst() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        let main = try #require(rig.world.mainPID)
        let mcp = try #require(rig.world.spawnLingeringMCP())
        rig.world.update { state in
            state.quitMode = .veto(allowAfter: nil)
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(30)) { _, _ in rig.switcher.forceQuitNow() }
        }
        let result = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false)
        #expect(result.outcome == "switched")
        #expect(rig.world.read { $0.termedPIDs } == [mcp])
        #expect(rig.world.read { $0.killedPIDs } == [main])
    }

    /// One that does not go when asked is given a few seconds, then ended — once.
    @Test func whatDoesNotGoWhenAskedIsEndedAfterAFewSeconds() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        let main = try #require(rig.world.mainPID)
        let mcp = try #require(rig.world.spawnLingeringMCP())
        let t0 = rig.world.now()
        rig.world.update { state in
            state.quitMode = .veto(allowAfter: nil)
            state.ignoresTerm = [mcp]
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(30)) { _, _ in rig.switcher.forceQuitNow() }
        }
        let steps = TimedSteps(world: rig.world)
        let result = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false, progress: steps.append)
        #expect(result.outcome == "switched")
        #expect(rig.world.read { $0.termedPIDs } == [mcp])
        #expect(rig.world.read { $0.killedPIDs } == [main, mcp])
        // Asked at about 30 s, ended no sooner than the grace after that.
        let gone = try #require(steps.firstTime(of: .claudeQuit))
        #expect(gone.timeIntervalSince(t0) >= 30 + rig.switcher.options.forcedTreeGrace)
    }

    /// Even a force quit can fail to finish. Then the switch stops and says what happened in its
    /// own words — Claude was ended, so "nothing was changed" would not be true — the sign-in is
    /// as it was, and Claude is started again rather than left closed.
    @Test func aForceQuitThatDoesNotFinishSaysSo() throws {
        let rig = try Rig.make(); defer { rig.cleanup() }
        let mcp = try #require(rig.world.spawnLingeringMCP())
        let before = rig.liveFingerprint()
        rig.world.update { state in
            state.quitMode = .veto(allowAfter: nil)
            state.ignoresTerm = [mcp]
            state.survivesKill = [mcp]
            FakeWorld.schedule(&state, at: state.now.addingTimeInterval(30)) { _, _ in rig.switcher.forceQuitNow() }
        }
        let err = switcherError { _ = try rig.switcher.switchTo(FakeIdentity.b.key, confirmed: false) }
        guard case .forcedQuitIncomplete(let waited) = err else {
            Issue.record("expected forcedQuitIncomplete, got \(String(describing: err))"); return
        }
        #expect(waited >= 30)
        #expect(err?.code == "forced_quit_incomplete")
        #expect(rig.world.read { $0.killedPIDs }.filter { $0 == mcp }.count == 1)
        #expect(rig.liveFingerprint() == before)
        #expect(rig.world.mainPID != nil)
        #expect(rig.world.read { $0.launches } == 1)
        #expect(rig.world.isAgentLoaded(AgentFixture.keepaliveLabel))
        #expect(!rig.switcher.isLocked())
    }

    /// That message never says nothing was changed — the words a quit that timed out ends with —
    /// in any language, and says how long it waited.
    @Test(arguments: AppLanguage.allCases)
    func theMessageAfterAForceQuitDoesNotSayNothingChanged(language: AppLanguage) throws {
        let nothingChanged: [AppLanguage: String] = [
            .en: "Nothing was changed", .ko: "아무것도 바뀌지 않았습니다", .ja: "何も変更されていません",
            .es: "No se cambió nada", .zhHans: "未做任何更改",
        ]
        let words = try #require(nothingChanged[language])
        #expect(L10n.string(.errQuitTimeout, language: language, [42]).contains(words))
        let forced = L10n.string(.errForcedQuitIncomplete, language: language, [42])
        #expect(forced.contains("42"))
        #expect(!forced.contains(words), "\(language.rawValue)")
        #expect(!L10n.string(.stepClaudeQuit, language: language).isEmpty)
    }

    // MARK: - On screen

    /// The two waits are waits for Claude and nothing else is: the screen uses it to tell where
    /// one wait's choice ends.
    @Test func onlyTheTwoWaitsAreWaitsForClaude() {
        #expect(SwitchStep.waitingForClaudeQuit(seconds: 3).isWaitForClaude)
        #expect(SwitchStep.waitingForClaudeDialog(seconds: 30).isWaitForClaude)
        for step: SwitchStep in [.preflight, .suspendingRelaunchers, .quittingClaude, .claudeQuit, .capturingOutgoing,
                                 .backingUp, .swapping, .launching, .verifying, .rollingBack, .restoringRelaunchers, .done] {
            #expect(!step.isWaitForClaude, "\(step)")
            #expect(!step.offersForceQuit, "\(step)")
        }
    }

    private func source(_ name: String) throws -> String {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ClaudeSwitcher")
        return try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    }

    /// The screen offers the way out once per wait, not once per run: the first step that is not
    /// a wait ends the choice, and a choice counts as made only when the engine took it.
    @Test func theChoiceBelongsToOneWait() throws {
        let model = try source("SwitcherModel.swift")
        #expect(model.contains("if !step.isWaitForClaude { self.forceQuitChosen = false }"))
        #expect(model.contains("guard let wait = switcher.forceQuitWait else { return }"))
        #expect(model.contains("forceQuitChosen = switcher.requestForceQuit(wait: wait)"))
        #expect(!model.contains("forceQuitChosen = true"))
    }

    /// The way to the steps is named for what it is and says whether it is open; it does not
    /// read the whole list out again every second of a wait.
    @Test func theStepsDisclosureSaysWhetherItIsOpen() throws {
        let views = try source("Views.swift")
        #expect(views.contains(".accessibilityValue(expanded ? L10n.t(.usageGuideExpandedA11y) : L10n.t(.usageGuideCollapsedA11y))"))
        // The list itself is read as one sentence where it stands, and nowhere else.
        #expect(views.components(separatedBy: "L10n.t(.uiStepsAx,").count == 2)
    }
}

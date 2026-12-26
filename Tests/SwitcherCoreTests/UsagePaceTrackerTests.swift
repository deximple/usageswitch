import Foundation
import Testing
@testable import SwitcherCore

private let epoch = Date(timeIntervalSince1970: 1_800_000_000)
private let hour = 3600.0
private let day = 86_400.0

@Suite("Usage pace tracker")
struct UsagePaceTrackerTests {
    /// Times are seconds after the epoch.
    private func limit(_ used: Double, _ reset: Double?, _ minutes: Int? = 10080, _ scope: String? = nil) -> UsageWindow {
        UsageWindow(scope: scope, durationMinutes: minutes, usedPercent: used,
                    resetsAt: reset.map { epoch.addingTimeInterval($0) })
    }
    private func row(_ id: String, at: Double, _ windows: [UsageWindow], login: String? = nil,
                     state: UsageState = .ok) -> AccountUsage {
        let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
        return AccountUsage(id: id, provider: UsageProvider(rawValue: parts[0])!, accountRef: parts[1], label: "", plan: nil,
                            windows: windows, state: state, readAt: epoch.addingTimeInterval(at), toolVersion: nil,
                            identityKey: login)
    }
    private func said(_ tracker: UsagePaceTracker, _ usage: AccountUsage, _ index: Int = 0) -> UsagePace.Reading? {
        tracker.readings[UsagePriority.key(usage, usage.windows[index])]
    }
    /// Seconds from the reading to the projected end; nil when it does not say one.
    private func runsOut(_ tracker: UsagePaceTracker, _ usage: AccountUsage, _ index: Int = 0) -> Double? {
        guard case .depleting(let at)? = said(tracker, usage, index) else { return nil }
        return at.timeIntervalSince(usage.readAt).rounded()
    }

    @Test("a saved Claude account needs no fingerprint: its row is one account's",
          arguments: [("claude:app:x", nil), ("codex:a", "k")] as [(String, String?)])
    func knownLogin(id: String, login: String?) {
        var tracker = UsagePaceTracker()
        // The session contradicts its earlier reading, so only the known sign-in can join the week.
        tracker.update([row(id, at: 0, [limit(80, 2 * hour, 300), limit(51, 3 * day)], login: login)])
        let second = row(id, at: 300, [limit(10, 2 * hour, 300), limit(57, 3 * day)], login: login)
        #expect(said(tracker, second, 1) == .unknown)
        tracker.update([second])
        #expect(runsOut(tracker, second, 1) == 2150)
    }

    @Test("the second read of a new cycle has a speed", arguments: [(64.0, 100.0, 5 * hour, 300), (100, 4 * day, 7 * day, 10080)])
    func newCycle(used: Double, reset: Double, length: Double, minutes: Int) {
        var tracker = UsagePaceTracker()
        tracker.update([row("codex:a", at: 0, [limit(used, reset, minutes)], login: "k")])
        tracker.update([row("codex:a", at: 320, [limit(2, 320 + length, minutes)], login: "k")])
        let second = row("codex:a", at: 640, [limit(8, 320 + length, minutes)], login: "k")
        tracker.update([second])
        #expect(runsOut(tracker, second) == 4907)
    }

    @Test("a chain that broke takes nothing along, and a window past its reset starts none")
    func freshStart() {
        var tracker = UsagePaceTracker()
        for (at, session, week) in [(0.0, 80.0, 30.0), (320, 82, 31), (640, 10, 32), (960, 11, 33)] {  // another account from 640 s on
            tracker.update([row("claude:cli", at: at, [limit(session, 2 * hour, 300), limit(week, 3 * day)])])
        }
        #expect(tracker.readings["claude:cli/weekly/"] == .unknown)  // not 3 points since the first account's read
        tracker.update([row("codex:a", at: 20, [limit(90, 10, 300)], login: "k")])
        let late = row("codex:a", at: 340, [limit(96, 600, 300)], login: "k")
        tracker.update([late])
        #expect(said(tracker, late) == .unknown)
    }

    @Test("a reset that wobbles keeps the chain, another reset ends it",
          arguments: [(1.0, true), (25, true), (300, true), (600, true), (601, false), (-25, true), (-601, false)])
    func wobble(shift: Double, joins: Bool) {
        var tracker = UsagePaceTracker()
        tracker.update([row("codex:a", at: 0, [limit(40, 3 * day)], login: "k")])
        let second = row("codex:a", at: 320, [limit(46, 3 * day + shift)], login: "k")
        tracker.update([second])
        #expect((runsOut(tracker, second) != nil) == joins)
    }

    @Test("without a login the limits have to agree, and one under way has to say so")
    func limitsAsEvidence() {
        func second(_ first: [UsageWindow], _ then: [UsageWindow], id: String = "claude:cli") -> (UsagePaceTracker, AccountUsage) {
            var tracker = UsagePaceTracker()
            let later = row(id, at: 320, then)
            tracker.update([row(id, at: 0, first)]); tracker.update([later])
            return (tracker, later)
        }
        // One limit under way confirms; one still waiting for its first use neither confirms nor denies.
        var (tracker, usage) = second([limit(0, 5 * hour, 300, "A"), limit(20, 3 * day, 10080, "B")],
                                      [limit(0, 320 + 5 * hour, 300, "A"), limit(26, 3 * day, 10080, "B")],
                                      id: "antigravity:current")
        #expect(said(tracker, usage, 0) == .steady && runsOut(tracker, usage, 1) == 3947)
        (tracker, usage) = second([limit(0, 5 * hour, 300)], [limit(6, 200 + 5 * hour, 300)])
        #expect(said(tracker, usage) == .unknown)
        // The session starts over while the week goes on.
        (tracker, usage) = second([limit(64, 100, 300), limit(40, 3 * day)], [limit(2, 100 + 5 * hour, 300), limit(46, 3 * day)])
        #expect(said(tracker, usage, 0) == .unknown && runsOut(tracker, usage, 1) == 2880)
        // A session that had no reset yet says nothing against it.
        (tracker, usage) = second([limit(0, nil, 300), limit(40, 3 * day)], [limit(3, 5 * hour, 300), limit(46, 3 * day)])
        #expect(runsOut(tracker, usage, 1) == 2880)
        // Another account under the same row: another reset, or a limit that fell where it could not.
        (tracker, usage) = second([limit(36, 3 * day)], [limit(42, 5 * day)])
        #expect(said(tracker, usage) == .unknown)
        (tracker, usage) = second([limit(80, 2 * hour, 300), limit(36, 3 * day)], [limit(10, 2 * hour, 300), limit(42, 3 * day)])
        #expect(said(tracker, usage, 1) == .unknown)
        // One whose week starts over at the same hour: the session tells them apart.
        for session in [35.0, 10] {
            (tracker, usage) = second([limit(30, 2 * hour, 300), limit(36, 3 * day)], [limit(session, 4 * hour, 300), limit(42, 3 * day)])
            #expect(said(tracker, usage, 1) == .unknown)
        }
        // A session that started over, or was not there before, confirms nothing.
        for (used, reset) in [(64.0, 100.0), (0, nil)] as [(Double, Double?)] {
            (tracker, usage) = second([limit(used, reset, 300), limit(0, 7 * day)], [limit(2, 100 + 5 * hour, 300), limit(6, 200 + 7 * day)])
            #expect(said(tracker, usage, 1) == .unknown)
        }
        // One whose reset went away, as Antigravity's does once it is unused, denies nothing.
        (tracker, usage) = second([limit(64, 100, 300), limit(40, 3 * day)], [limit(0, nil, 300), limit(46, 3 * day)], id: "antigravity:current")
        #expect(runsOut(tracker, usage, 1) == 2880)
        // A limit that does not say how long it is may start over for everyone at one moment.
        (tracker, usage) = second([limit(20, 9 * hour, nil)], [limit(26, 9 * hour, nil)], id: "gemini:current")
        #expect(said(tracker, usage) == .unknown)
        // Copilot's does say, but it is the 1st of the month for every account.
        (tracker, usage) = second([limit(20, 3 * day, 43200)], [limit(26, 3 * day, 43200)], id: "copilot:current")
        #expect(said(tracker, usage) == .unknown)
    }

    @Test("a login that came, went or changed is another one", arguments: [(nil, "k"), ("k", nil), ("a", "b")] as [(String?, String?)])
    func otherLogin(before: String?, after: String?) {
        var tracker = UsagePaceTracker()
        tracker.update([row("devin:current", at: 0, [limit(30, 3 * day)], login: before)])
        let second = row("devin:current", at: 320, [limit(36, 3 * day)], login: after)
        tracker.update([second])
        #expect(said(tracker, second) == .unknown)
    }

    @Test("the same reading may arrive again and again")
    func idempotent() {
        var often = UsagePaceTracker(), once = UsagePaceTracker()
        for (at, used) in [(0.0, 40.0), (320, 41), (640, 42), (960, 43)] {
            let usage = row("codex:a", at: at, [limit(used, 3 * day)], login: "k")
            often.update([usage], provider: .codex); often.update([usage]); often.update([usage])
            once.update([usage])
            #expect(often.readings == once.readings)
        }
        let last = row("codex:a", at: 960, [limit(43, 3 * day)], login: "k")
        #expect(runsOut(often, last) == 18240)  // 3 points over 960 s, 57 to go
    }

    @Test("a read within a minute of the last one leaves what was said")
    func tooSoonToMeasure() {
        func codex(_ at: Double, _ used: Double, _ reset: Double = 3 * day, login: String = "k",
                   state: UsageState = .ok) -> AccountUsage {
            row("codex:a", at: at, [limit(used, reset)], login: login, state: state)
        }
        var tracker = UsagePaceTracker()
        tracker.update([codex(0, 40)]); tracker.update([codex(320, 46)])
        #expect(runsOut(tracker, codex(320, 46)) == 2880)
        var failed = tracker  // a read that failed in between takes nothing away
        failed.update([codex(335, 46, state: .failed(.timeout))])
        #expect(failed.readings.isEmpty)
        failed.update([codex(365, 46)])
        #expect(runsOut(failed, codex(320, 46)) == 2880)
        for soon in [350.0, 379] {
            tracker.update([codex(soon, 46)])
            #expect(runsOut(tracker, codex(320, 46)) == 2880)
        }
        tracker.update([codex(660, 52)])
        #expect(runsOut(tracker, codex(660, 52)) == 2720)  // 6 points over the 340 s since the last one that counted
        var switched = tracker
        switched.update([codex(690, 20, 2 * day, login: "other")])
        #expect(said(switched, codex(690, 20)) == .unknown)
        tracker.update([codex(690, 0, 690 + 7 * day)])
        #expect(said(tracker, codex(690, 0)) == .unknown)
    }

    /// Reads 320 s apart, and the last one 30 s after the one before it.
    @Test("more use within a minute ends every verdict but a warning", arguments: [
        ([30, 30, 45], 3 * day, false),         // nothing was being used
        ([28, 30, 32, 50], 2 * hour, false),    // it would have lasted to the reset
        ([40, 46, 47], 3 * day, true),          // it was running out, and still is
    ] as [([Double], Double, Bool)])
    func moreUseWithinAMinute(used: [Double], reset: Double, stays: Bool) {
        func codex(_ at: Double, _ used: Double) -> AccountUsage { row("codex:a", at: at, [limit(used, reset)], login: "k") }
        var tracker = UsagePaceTracker()
        for (index, used) in used.dropLast().enumerated() { tracker.update([codex(Double(index) * 320, used)]) }
        let before = said(tracker, codex(0, 0))
        #expect(before != .unknown)
        tracker.update([codex(Double(used.count - 2) * 320 + 30, used[used.count - 1])])
        #expect(said(tracker, codex(0, 0)) == (stays ? before : .unknown))
    }

    @Test("the read a session's reset asks for does not end the week's verdict")
    func readAtAReset() {
        func claude(_ at: Double, _ session: Double, _ reset: Double, _ week: Double) -> AccountUsage {
            row("claude:cli", at: at, [limit(session, reset, 300), limit(week, 3 * day)])
        }
        var tracker = UsagePaceTracker()
        tracker.update([claude(0, 80, 340, 40)]); tracker.update([claude(320, 90, 340, 46)])
        let week = said(tracker, claude(320, 90, 340, 46), 1)
        tracker.update([claude(350, 0, 350 + 5 * hour, 46)])
        #expect(week != .unknown && said(tracker, claude(350, 0, 0, 46), 1) == week)
        #expect(said(tracker, claude(350, 0, 0, 46), 0) == .unknown)
    }

    @Test("one low answer on a reset that did not move starts no slope", arguments: ["codex:a", "claude:cli"])
    func oneLowAnswer(id: String) {
        func read(_ at: Double, _ used: Double) -> AccountUsage {
            row(id, at: at, [limit(used, 3 * day)], login: id == "codex:a" ? "k" : nil)
        }
        var tracker = UsagePaceTracker()
        tracker.update([read(0, 41)]); tracker.update([read(320, 0)], provider: read(0, 0).provider); tracker.update([read(320, 0)])
        #expect(said(tracker, read(320, 0)) == .unknown)  // nor does it say the limit lasts
        var corrected = tracker  // asked again at once, and the right number is back
        corrected.update([read(345, 41)])
        #expect(said(corrected, read(345, 41)) == .unknown)
        var glitch = tracker
        glitch.update([read(640, 41)])
        #expect(said(glitch, read(640, 41)) == .unknown)  // not "41 points in five minutes"
        glitch.update([read(960, 47)])
        #expect(runsOut(glitch, read(960, 47)) == 2827)
        var again = tracker  // asked again at once, it is still one answer
        again.update([read(345, 0)]); again.update([read(670, 41)])
        #expect(said(again, read(670, 41)) == .unknown)
        // The limit really was cleared: it is measured from the second low answer on.
        tracker.update([read(640, 3)])
        #expect(said(tracker, read(640, 3)) == .unknown)
        tracker.update([read(960, 9)])
        #expect(runsOut(tracker, read(960, 9)) == 4853)
    }

    @Test("a failed read has no speed; the next good one joins within ten minutes")
    func failedRead() {
        var tracker = UsagePaceTracker()
        tracker.update([row("codex:a", at: 0, [limit(45, 3 * day)], login: "k")])
        tracker.update([row("codex:a", at: 0, [limit(45, 3 * day)], login: "k", state: .failed(.timeout))])
        #expect(tracker.readings.isEmpty)
        let soon = row("codex:a", at: 330, [limit(51, 3 * day)], login: "k")
        tracker.update([soon])
        #expect(runsOut(tracker, soon) == 2695)
        let late = row("codex:a", at: 931, [limit(57, 3 * day)], login: "k")
        tracker.update([late])
        #expect(said(tracker, late) == .unknown)
    }

    @Test("one tool's update leaves the others alone; a tool, a row or a listing that went away is forgotten")
    func scopeAndForgetting() {
        func codex(_ at: Double, _ used: Double) -> AccountUsage { row("codex:a", at: at, [limit(used, 3 * day)], login: "k") }
        func claude(_ at: Double, _ used: Double) -> AccountUsage { row("claude:app:x", at: at, [limit(used, 3 * day)]) }
        var tracker = UsagePaceTracker()
        tracker.update([codex(0, 40), claude(0, 40)])
        tracker.update([codex(320, 46), claude(0, 40)], provider: .codex)
        #expect(runsOut(tracker, codex(320, 46)) == 2880 && said(tracker, claude(0, 40)) == .unknown)
        tracker.update([codex(320, 46), claude(320, 46)])
        #expect(runsOut(tracker, codex(320, 46)) == 2880 && runsOut(tracker, claude(320, 46)) == 2880)

        var noTool = tracker
        noTool.forget(.codex)
        #expect(said(noTool, codex(320, 46)) == nil && runsOut(noTool, claude(320, 46)) == 2880)
        noTool.update([codex(640, 52), claude(640, 52)])
        #expect(said(noTool, codex(640, 52)) == .unknown && runsOut(noTool, claude(640, 52)) == 2560)

        func other(_ at: Double, _ used: Double) -> AccountUsage { row("claude:app:y", at: at, [limit(used, 3 * day)]) }
        var noRow = tracker
        noRow.update([codex(320, 46), claude(320, 46), other(0, 40)]); noRow.update([codex(320, 46), claude(320, 46), other(320, 46)])
        noRow.forget(rowID: "claude:app:x")
        #expect(said(noRow, claude(320, 46)) == nil && runsOut(noRow, other(320, 46)) == 2880)
        noRow.update([codex(320, 46), claude(640, 52), other(640, 52)])
        #expect(said(noRow, claude(640, 52)) == .unknown && runsOut(noRow, codex(320, 46)) == 2880 && runsOut(noRow, other(640, 52)) == 2560)

        var unlisted = tracker
        unlisted.update([claude(320, 46)])
        unlisted.update([codex(640, 52), claude(320, 46)])
        #expect(said(unlisted, codex(640, 52)) == .unknown)
        unlisted = tracker
        unlisted.update([], provider: .codex)
        unlisted.update([codex(640, 52)], provider: .codex)
        #expect(said(unlisted, codex(640, 52)) == .unknown)
    }

    @Test("a clock set back costs one read")
    func clockSetBack() {
        var tracker = UsagePaceTracker()
        func codex(_ at: Double, _ used: Double) -> AccountUsage { row("codex:a", at: at, [limit(used, 3 * day)], login: "k") }
        tracker.update([codex(3600, 40)]); tracker.update([codex(0, 41)])
        #expect(said(tracker, codex(0, 41)) == .unknown)
        tracker.update([codex(320, 47)])
        #expect(runsOut(tracker, codex(320, 47)) == 2827)
    }

    @Test("one tool's rows are read on their own, without disturbing peers or leaking across logins")
    func partialPaceUpdate() throws {
        let session = limit(50, 4 * hour, 300)
        func work(_ used: Double, at: Double, login: String, state: UsageState = .ok) -> AccountUsage {
            row("codex:work", at: at, [limit(used, 4 * hour, 300)], login: login, state: state)
        }
        let claude = row("claude:app:x", at: 0, [limit(57, 3 * day)])
        var tracker = UsagePaceTracker()
        tracker.update([row("codex:old", at: -300, [session], login: "gone"), work(40, at: -300, login: "login-1"),
                        row("claude:app:x", at: -300, [limit(51, 3 * day)])])
        tracker.update([claude], provider: .claude)
        let peer = said(tracker, claude)
        #expect(runsOut(tracker, claude) == 2150)

        tracker.update([work(50, at: 0, login: "login-1"), claude], provider: .codex)
        #expect(said(tracker, claude) == peer)
        #expect(tracker.readings["codex:old/session/"] == nil)
        #expect(runsOut(tracker, work(50, at: 0, login: "login-1")) == 1500)

        var switched = tracker
        switched.update([work(50, at: 0, login: "login-2"), claude], provider: .codex)
        #expect(said(switched, work(50, at: 0, login: "login-2")) == .unknown && said(switched, claude) == peer)

        tracker.update([work(50, at: 0, login: "login-1", state: .failed(.timeout)), claude], provider: .codex)
        #expect(said(tracker, work(50, at: 0, login: "login-1")) == nil && said(tracker, claude) == peer)
    }
}

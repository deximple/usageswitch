import Darwin
import Foundation
import Testing
@testable import SwitcherCore

private struct FixedScreen: AntigravityUsageScreenReading {
    let result: AntigravityScreenResult

    func read(executable: URL?, now: Date) -> AntigravityScreenResult { result }
}

private final class CountingScreen: AntigravityUsageScreenReading, @unchecked Sendable {
    private let lock = NSLock()
    private let results: [AntigravityScreenResult]
    private var index = 0
    private var count = 0

    init(_ results: [AntigravityScreenResult]) {
        self.results = results
    }

    var readCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func read(executable: URL?, now: Date) -> AntigravityScreenResult {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        guard index < results.count else {
            return results.last ?? .failure(.failed(.timeout))
        }
        defer { index += 1 }
        return results[index]
    }
}

private struct FixedPTY: AntigravityPTYExecuting {
    let data: Data

    func run(executable: URL, workingDirectory: URL,
             environment: [String: String]) -> AntigravityPTYResult {
        AntigravityPTYResult(outcome: .completed, output: data, childPID: nil)
    }
}

private struct OutcomePTY: AntigravityPTYExecuting {
    let outcome: AntigravityPTYResult.Outcome

    func run(executable: URL, workingDirectory: URL,
             environment: [String: String]) -> AntigravityPTYResult {
        AntigravityPTYResult(outcome: outcome, output: Data(), childPID: nil)
    }
}

private final class RecordingPTY: AntigravityPTYExecuting, @unchecked Sendable {
    let data: Data
    private(set) var workingDirectory: URL?

    init(data: Data) { self.data = data }

    func run(executable: URL, workingDirectory: URL,
             environment: [String: String]) -> AntigravityPTYResult {
        self.workingDirectory = workingDirectory
        return AntigravityPTYResult(outcome: .completed, output: data, childPID: nil)
    }
}

private final class MutableUsageClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date

    init(_ date: Date) { self.date = date }

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return date
    }

    func advance(_ interval: TimeInterval) {
        lock.lock()
        date.addTimeInterval(interval)
        lock.unlock()
    }
}

@Suite("Antigravity VT parser hardening (audit B-09)")
struct AntigravityVTParserTests {
    private func screen(_ bytes: String, columns: Int = 40, rows: Int = 4) -> AntigravityVTScreenBuffer {
        var buffer = AntigravityVTScreenBuffer(columns: columns, rows: rows)
        buffer.feed(Data(bytes.utf8))
        return buffer
    }

    @Test func hugeControlParametersAreClamped() {
        // Int.max parameters must not trap or corrupt the buffer — each value() read clamps
        // to 10,000 (audit B-09).
        let max_ = "\u{1b}[9223372036854775807"
        for final in ["C", "B", "A", "D", "G", "d", "H"] {
            var buffer = AntigravityVTScreenBuffer(columns: 40, rows: 4)
            buffer.feed(Data(("x" + max_ + final).utf8))
            _ = buffer.lines
        }
        // an unknown final marks the buffer untrusted instead of trusting a half-parsed screen
        var buffer = AntigravityVTScreenBuffer(columns: 40, rows: 4)
        buffer.feed(Data("\u{1b}[5z".utf8))
        #expect(buffer.untrusted)
    }

    @Test("the prompt marker row is seen (audit B-09)")
    func promptMarkerRow() {
        var buffer = AntigravityVTScreenBuffer(columns: 80, rows: 4)
        buffer.feed(Data("? for shortcuts\n".utf8))
        #expect(buffer.hasMainInputPrompt)
        #expect(!buffer.untrusted)
    }

    @Test("stage-by-stage capture state (audit B-09)")
    func captureStages() throws {
        let data = try Data(contentsOf:
            URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("Fixtures/Antigravity/agy-usage-raw.bin"))
        var stage1 = AntigravityVTScreenBuffer()
        stage1.feed(data[0..<2980])
        #expect(!stage1.untrusted)
        #expect(stage1.hasMainInputPrompt)
        stage1.feed(data[2980..<3909])
        #expect(stage1.hasUsageInput)
        stage1.feed(data[3909..<6809])
        #expect(stage1.hasQuotaTitle)
    }

    @Test("agy 1.5.27: with its model notice above the prompt, the command menu still lets Enter run /usage")
    func agy1527CaptureStages() throws {
        // A real 1.5.27 capture, redacted: the banner warns that the saved model was retired
        // ("⚠ Warning" / "⎿ …") on every start until the user picks another model.
        let data = try Data(contentsOf:
            URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("Fixtures/Antigravity/agy-1.5.27-usage-raw.bin"))
        var buffer = AntigravityVTScreenBuffer()
        buffer.feed(data[0..<6010])
        #expect(!buffer.untrusted)
        #expect(buffer.hasMainInputPrompt)
        buffer.feed(data[6010..<7346])
        #expect(buffer.lines.contains { $0.hasPrefix("⚠ Warning") })
        #expect(!buffer.hasMainInputPrompt) // so the command-menu rule is the one deciding
        #expect(buffer.hasCommandMenu)
        #expect(buffer.canSubmitUsage)
        buffer.feed(data[7346...])
        #expect(buffer.hasQuotaTitle)
        #expect(!buffer.untrusted)
    }

    @Test("the real capture leaves the buffer trusted (audit B-09)")
    func realCaptureStaysTrusted() throws {
        var buffer = AntigravityVTScreenBuffer()
        buffer.feed(try Data(contentsOf:
            URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("Fixtures/Antigravity/agy-usage-raw.bin")))
        #expect(!buffer.untrusted)
    }

    @Test("safe sequences stay trusted, grid-changing ones do not")
    func trustedSequenceRules() {
        // ESC[31m SGR, ESC[>4;1m private, ESC[ q intermediate, ESC[?25l mode: all no-ops.
        for seq in ["\u{1b}[31m", "\u{1b}[>4;1m", "\u{1b}[ q", "\u{1b}[?25l"] {
            var buffer = AntigravityVTScreenBuffer(columns: 20, rows: 2)
            buffer.feed(Data(seq.utf8))
            #expect(!buffer.untrusted, "\(seq.debugDescription) marked untrusted")
        }
        // Unimplemented cursor/cell movement marks untrusted.
        for seq in ["\u{1b}[2L", "\u{1b}[3S"] {
            var buffer = AntigravityVTScreenBuffer(columns: 20, rows: 2)
            buffer.feed(Data(seq.utf8))
            #expect(buffer.untrusted, "\(seq.debugDescription) stayed trusted")
        }
    }

    @Test func aHugeDeleteKeepsTheRowWidth() {
        // DCH larger than the rest of the row must not grow it; repeated, it grew without bound.
        var buffer = AntigravityVTScreenBuffer(columns: 40, rows: 4)
        buffer.feed(Data(("abcdefghij\u{1b}[3G" + String(repeating: "\u{1b}[10000P", count: 5) + "XY").utf8))
        #expect(buffer.rowWidths.allSatisfy { $0 == 40 })
        #expect(buffer.lines.first == "abXY")
        var middle = AntigravityVTScreenBuffer(columns: 10, rows: 1)
        middle.feed(Data("0123456789\u{1b}[3G\u{1b}[2P".utf8))
        #expect(middle.lines.first == "01456789")
        #expect(middle.rowWidths == [10])
    }

    @Test func eraseCharacterClearsCells() {
        // `> /usage` followed by stray text, then cursor back to col 9 + ESC[39X blanks the
        // trailing cells and the exact `/usage` row returns (audit B-09).
        var buffer = AntigravityVTScreenBuffer(columns: 80, rows: 4)
        buffer.feed(Data("> /usage garbage\u{1b}[9G\u{1b}[39X".utf8))
        let row = buffer.lines.first { $0.hasPrefix(">") } ?? ""
        #expect(row == "> /usage")
        #expect(buffer.hasUsageInput)
        // the real echo row carries a hint after whitespace — still the /usage command
        var hint = AntigravityVTScreenBuffer(columns: 80, rows: 4)
        hint.feed(Data("> /usage   View model quota usage".utf8))
        #expect(hint.hasUsageInput)
        // a different command sharing the prefix is not a match
        var other = AntigravityVTScreenBuffer(columns: 80, rows: 4)
        other.feed(Data("> /usage-report".utf8))
        #expect(!other.hasUsageInput)
    }

    @Test func deleteTabAndReverseIndexWork() {
        // DCH removes cells in place: "0123" + "6789".
        var dch = AntigravityVTScreenBuffer(columns: 20, rows: 2)
        dch.feed(Data("0123456789\u{1b}[5G\u{1b}[2P".utf8))
        #expect(dch.lines[0].hasPrefix("01236789"))
        // CBT from column 16 back two tab stops lands at column 0.
        var cbt = AntigravityVTScreenBuffer(columns: 40, rows: 2)
        cbt.feed(Data("aaaaaaaaaaaaaaaa\u{1b}[2ZX".utf8))
        #expect(cbt.lines[0].hasPrefix("X"))
        // RI at row 0 scrolls the screen content down one line.
        var ri = AntigravityVTScreenBuffer(columns: 10, rows: 3)
        ri.feed(Data("top\u{1b}M".utf8))
        #expect(ri.lines[1].hasPrefix("top"))
    }
}


@Suite("Antigravity Enter gate")
struct AntigravityEnterGateTests {
    private func screen(_ text: String) -> AntigravityVTScreenBuffer {
        var buffer = AntigravityVTScreenBuffer()
        buffer.feed(Data(text.replacingOccurrences(of: "\n", with: "\r\n").utf8))
        return buffer
    }

    @Test func theMainPromptWithTheTypedCommandMaySubmit() {
        #expect(screen("> /usage\n? for shortcuts").canSubmitUsage)
    }

    @Test("agy 1.5.9 swaps the shortcuts hint for a command menu once a slash command is typed")
    func theCommandMenuWithUsageSelectedMaySubmit() {
        #expect(screen("""
        > /usage
        > /usage                 View model quota usage
          /using-agent-skills    Discovers and invokes agent skills.
        ↑/↓ Navigate · enter Select · tab Complete
        esc to cancel
        """).canSubmitUsage)
    }

    @Test func aMenuWithAnotherCommandSelectedNeverSubmits() {
        // Enter would run the selected row, not the typed text.
        #expect(!screen("""
        > /usage
          /usage                 View model quota usage
        > /using-agent-skills    Discovers and invokes agent skills.
        ↑/↓ Navigate · enter Select · tab Complete
        esc to cancel
        """).canSubmitUsage)
    }

    @Test func neitherPromptNorMenuNeverSubmits() {
        #expect(!screen("> /usage\nSomething else entirely").canSubmitUsage)
        #expect(!screen("↑/↓ Navigate · enter Select · tab Complete").canSubmitUsage)
    }

    @Test("the screen agy 1.5.9 really shows, banner and scroll hint included, may submit")
    func theRealCommandMenuMaySubmit() {
        #expect(screen("""
        ▄▀▀▄        Antigravity CLI 1.5.9
        ▀▀▀▀▀▀▀▀      Gemini 4 Argon (High)
        ┃ Introducing Gemini 4 Hydrogen
        ┃ esc to dismiss
        ──────────────────────────────
        > /usage
        ──────────────────────────────
        > /usage                 View model quota usage
          /using-agent-skills    Discovers and invokes agent skills.
        ↓ 1 more
        ↑/↓ Navigate · enter Select · tab Complete
        esc to cancel
        """).canSubmitUsage)
    }

    @Test("agy 1.5.27 puts a notice above the prompt: its ⚠ and ⎿ rows are not a selection")
    func aNoticeAboveThePromptIsNotASelection() {
        #expect(screen("""
        ▄▀▀▄        Antigravity CLI 1.5.27
        ▀▀▀▀▀▀       Someone (Google AI Ultra)
        ▀▀▀▀▀▀▀▀      Gemini 4 Neon (High)
        ⚠ Warning
        ⎿  "Gemini 4 Argon (High)" is no longer available. Using "Gemini 4 Neon (High)".
        ┃ Auto is now the default agent mode
        ┃ Press Shift+Tab to switch agent modes, or change Agent Mode in /config.
        ┃ esc to dismiss
        ──────────────────────────────
        > /usage
        ──────────────────────────────
        > /usage                 View model quota usage
        /using-agent-skills      Discovers and invokes agent skills.
        ↓ 1 more
        ↑/↓ Navigate · enter Select · tab Complete
        esc to cancel                                       auto · Gemini 4 Neon · high
        """).canSubmitUsage)
    }

    @Test func aNoticeAboveThePromptDoesNotExcuseAForeignSelectionBelowIt() {
        #expect(!screen("""
        ⚠ Warning
        ⎿  "Gemini 4 Argon (High)" is no longer available. Using "Gemini 4 Neon (High)".
        ──────────────────────────────
        > /usage
        ──────────────────────────────
          /usage                 View model quota usage
        > /using-agent-skills    Discovers and invokes agent skills.
        ↑/↓ Navigate · enter Select · tab Complete
        """).canSubmitUsage)
    }

    @Test func aSelectionListAboveTheTypedCommandNeverSubmits() {
        // Its own navigation hint says it is a list Enter may act on, not a notice.
        #expect(!screen("""
        Delete the workspace cache?
        > Yes
          No
        ↑/↓ Navigate · enter Select
        ──────────────────────────────
        > /usage
        ──────────────────────────────
        > /usage                 View model quota usage
          /using-agent-skills    Discovers and invokes agent skills.
        ↑/↓ Navigate · enter Select · tab Complete
        """).canSubmitUsage)
    }

    @Test func aBoxedMenuWithUsageSelectedMaySubmit() {
        #expect(screen("""
        > /usage
        │ > /usage               View model quota usage │
        │   /status              Show status            │
        ↑/↓ Navigate · enter Select · tab Complete
        """).canSubmitUsage)
    }

    @Test("a menu is trusted only when its selection can be read: any other mark below the typed command withholds Enter",
          arguments: [
            "> /usage\n❯ /status              Show status\n  /usage               View model quota usage",
            "> /usage\n>  /status             Show status\n  /usage               View model quota usage",
            "> /usage\n│ > /status            Show status │\n│   /usage             View usage  │",
            "> /usage\n→ /status              Show status",
            // A dialog that opened over the typed command: its selection is not a command at all.
            "> /usage\nDelete the workspace cache?\n> Yes\n  No",
            "> /usage\nDelete the workspace cache?\n● Yes\n○ No",
          ])
    func anUnreadableOrForeignSelectionNeverSubmits(_ body: String) {
        #expect(!screen(body + "\n↑/↓ Navigate · enter Select · tab Complete").canSubmitUsage)
    }

    @Test func aMenuThatMarksNoSelectionNeverSubmits() {
        // Only the typed row carries a mark: which row Enter would run is unknown.
        #expect(!screen("""
        > /usage
          /usage                 View model quota usage
          /using-agent-skills    Discovers and invokes agent skills.
        ↑/↓ Navigate · enter Select · tab Complete
        """).canSubmitUsage)
    }

    @Test func aTrustPromptNeverSubmits() {
        #expect(!screen("""
        Do you trust the contents of this project?
        > /usage
        ↑/↓ Navigate · enter Select · tab Complete
        """).canSubmitUsage)
    }
}

@Suite("Antigravity screen parser")
struct AntigravityScreenTests {
    private var fixture: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/Antigravity/agy-usage-raw.bin")
    }

    @Test("redacted agy capture produces the five quota windows")
    func capture() throws {
        let bytes = try Data(contentsOf: fixture)
        let windows = try #require(AntigravityUsageScreen.parse(
            bytes, now: Date(timeIntervalSince1970: 1_700_000_000)))
        #expect(windows.count == 5)
        #expect(windows.map(\.scope) == [
            "Gemini Models", "Gemini Models", "Claude And Gpt Models",
            "Claude And Gpt Models", "Gemini 4 Argon",
        ])
        #expect(windows.map(\.durationMinutes) == [10_080, 300, 10_080, 300, 10_080])
        #expect(windows.allSatisfy { $0.usedPercent == 0 && $0.resetsAt == nil })
    }

    @Test("agy 1.5.27 capture produces its four quota windows")
    func capture1527() throws {
        let bytes = try Data(contentsOf: fixture.deletingLastPathComponent()
            .appendingPathComponent("agy-1.5.27-usage-raw.bin"))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let windows = try #require(AntigravityUsageScreen.parse(bytes, now: now))
        #expect(windows.map(\.scope) == [
            "Gemini Models", "Gemini Models", "Claude And Gpt Models", "Claude And Gpt Models",
        ])
        #expect(windows.map(\.durationMinutes) == [10_080, 300, 10_080, 300])
        let used: [Double] = [98.76, 5.28, 93.69, 0]
        #expect(zip(windows.map(\.usedPercent), used).allSatisfy { abs($0 - $1) < 0.001 })
        let day: TimeInterval = 86_400
        let hour: TimeInterval = 3_600
        let minute: TimeInterval = 60
        let resets: [Date?] = [
            now.addingTimeInterval(3 * day + 3 * hour + 32 * minute),
            now.addingTimeInterval(3 * hour + 14 * minute),
            now.addingTimeInterval(5 * day + 23 * hour + 11 * minute),
            nil, // "Quota available": an untouched five-hour limit has no reset
        ]
        #expect(windows.map(\.resetsAt) == resets)
    }

    @Test("remaining percentage is inverted to used percentage")
    func remainingPercentage() throws {
        let data = Data("""
        Models & Quota
        GEMINI MODELS
        Weekly Limit Remaining
        [████] 37.5%
        """.utf8)
        let windows = try #require(AntigravityUsageScreen.parse(data, now: Date()))
        #expect(windows.count == 1)
        #expect(windows[0].usedPercent == 62.5)
        #expect(windows[0].durationMinutes == 10_080)
    }

    @Test("a group named after a dotted model version keeps its own limits")
    func dottedGroupHeading() throws {
        // Without the dot the heading is missed and its limits land under the group above.
        let data = Data("""
        Models & Quota
        GEMINI MODELS
        Weekly Limit Remaining
        [████] 80%
        GEMINI 3.5 PRO
        Weekly Limit Remaining
        [█] 5%
        """.utf8)
        let windows = try #require(AntigravityUsageScreen.parse(data, now: Date()))
        #expect(windows.map(\.scope) == ["Gemini Models", "Gemini 3.5 Pro"])
        #expect(windows.map(\.usedPercent) == [20, 95])
    }

    @Test("a percentage outside 0…100 fails the screen instead of reading as untouched")
    func outOfRangePercentage() {
        let data = Data("""
        Models & Quota
        GEMINI MODELS
        Weekly Limit Remaining
        [████] 250%
        """.utf8)
        #expect(AntigravityUsageScreen.parse(data, now: Date()) == nil)
    }

    @Test("two limits with the same group and length fail the screen: one of them is misplaced")
    func duplicateWindow() {
        let data = Data("""
        Models & Quota
        GEMINI MODELS
        Weekly Limit Remaining
        [████] 80%
        Weekly Limit Remaining
        [█] 5%
        """.utf8)
        #expect(AntigravityUsageScreen.parse(data, now: Date()) == nil)
    }

    @Test("agy 1.5.9 words the reset as \"Refreshes in\", with hours past a day")
    func refreshesInIsAReset() throws {
        let now = Date(timeIntervalSince1970: 1_794_584_700)
        let data = Data("""
        Models & Quota
        GEMINI MODELS
        Weekly Limit Remaining
        [████] 92.05%
        Refreshes in 139h 21m
        Five Hour Limit Remaining
        [████] 87.17%
        Refreshes in 2h 21m
        """.utf8)
        let windows = try #require(AntigravityUsageScreen.parse(data, now: now))
        #expect(windows.map(\.resetsAt) == [now.addingTimeInterval(139 * 3600 + 21 * 60),
                                            now.addingTimeInterval(2 * 3600 + 21 * 60)])
    }

    @Test("unrecognized screen fails so the caller can use the API")
    func missingTitle() {
        let screen = AntigravityUsageScreen(runner: FixedPTY(data: Data("no quota here".utf8)))
        let result = screen.read(executable: URL(fileURLWithPath: "/bin/agy"), now: Date())
        #expect(result.state == .unavailable(.schemaChanged))
        #expect(result.windows.isEmpty)
    }

    @Test("agy's folder-trust question is told apart from a screen the app can't read; the row fails alike")
    func trustQuestionIsToldApart() {
        let agy = URL(fileURLWithPath: "/bin/agy")
        let trust = AntigravityUsageScreen(runner: OutcomePTY(outcome: .trustPrompt)).read(executable: agy, now: Date())
        #expect(trust.state == .unavailable(.schemaChanged))
        #expect(trust.stoppedAtTrustPrompt)
        let other = AntigravityUsageScreen(runner: OutcomePTY(outcome: .promptNotReady)).read(executable: agy, now: Date())
        #expect(other.state == .unavailable(.schemaChanged))
        #expect(!other.stoppedAtTrustPrompt)
    }

    @Test("a CLI that is missing or would not start is not a dead connection")
    func screenThatNeverStarted() {
        let screen = AntigravityUsageScreen(runner: OutcomePTY(outcome: .failedToStart))
        #expect(screen.read(executable: nil, now: Date()).state == .unavailable(.cliMissing))
        #expect(screen.read(executable: URL(fileURLWithPath: "/usr/bin/true"), now: Date()).state == .failed(.cliFailedToStart))
        #expect(screen.read(executable: URL(fileURLWithPath: "/nonexistent/agy"), now: Date()).state == .unavailable(.cliMissing))
    }

    @Test("cursor movement, overwrite, erase controls, and alternate-screen clearing")
    func terminalControls() {
        var terminal = AntigravityVTScreenBuffer(columns: 12, rows: 3)
        terminal.feed(Data("abc\u{1b}[2DXY".utf8))
        #expect(terminal.lines[0].hasPrefix("aXY"))
        terminal.feed(Data("\u{1b}[2G\u{1b}[K".utf8))
        #expect(terminal.lines[0] == "a")
        terminal.feed(Data("\u{1b}[2J".utf8))
        #expect(terminal.lines.allSatisfy { $0.isEmpty })
        terminal.feed(Data("abc\u{1b}[?1049hXY".utf8))
        #expect(terminal.lines[0] == "XY")
    }

    @Test("main input marker gates usage and trust prompt blocks it")
    func promptGate() {
        var input = AntigravityVTScreenBuffer()
        input.feed(Data("Welcome\n? for shortcuts\n> /usage".utf8))
        #expect(input.hasMainInputPrompt)
        #expect(input.hasUsageInput)
        #expect(!input.hasTrustPrompt)

        var trust = AntigravityVTScreenBuffer()
        trust.feed(Data("Do you trust the contents of this project?\n> Yes, I trust this folder".utf8))
        #expect(trust.hasTrustPrompt)
        #expect(!trust.hasMainInputPrompt)
        #expect(!trust.hasUsageInput)
    }

    @Test("agy screen reader uses the user's home directory")
    func homeDirectory() throws {
        let data = try Data(contentsOf: fixture)
        let runner = RecordingPTY(data: data)
        let reader = AntigravityUsageScreen(runner: runner)
        let result = reader.read(executable: URL(fileURLWithPath: "/bin/agy"), now: Date())
        #expect(result.state == .ok)
        #expect(runner.workingDirectory == FileManager.default.homeDirectoryForCurrentUser)
    }

    @Test("unambiguous relative screen reset is parsed")
    func relativeReset() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let data = Data("""
        Models & Quota
        GEMINI MODELS
        Weekly Limit Remaining
        [████] 90%
        Resets in 1d 2h 3m
        """.utf8)
        let windows = try #require(AntigravityUsageScreen.parse(data, now: now))
        #expect(windows[0].resetsAt == now.addingTimeInterval(93_780))
    }
}

@Suite("Antigravity adapter", .serialized)
struct AntigravityUsageTests {
    private let home = URL(fileURLWithPath: "/tmp/antigravity-home")
    private let workdir = URL(fileURLWithPath: "/tmp/antigravity-work")
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private static let envelopeJSON = #"""
    {
      "conversation_id": "conv-123",
      "status": "SUCCESS",
      "response": "",
      "duration_seconds": 0,
      "num_turns": 0,
      "command": {
        "name": "usage",
        "data": {
          "description": "Account quota usage",
          "groups": [
            {
              "name": "Gemini Models",
              "buckets": [
                {
                  "id": "gemini-weekly",
                  "name": "Weekly Limit Remaining",
                  "window": "weekly",
                  "remaining_fraction": 0.958,
                  "reset_time": "2026-12-26T12:00:00Z"
                },
                {
                  "id": "gemini-5h",
                  "name": "Five Hour Limit Remaining",
                  "window": "5h",
                  "remaining_fraction": 0.75,
                  "reset_time": "2026-12-20T14:00:00Z"
                }
              ]
            },
            {
              "name": "Claude and GPT models",
              "buckets": [
                {
                  "id": "3p-weekly",
                  "name": "Weekly Limit Remaining",
                  "window": "weekly",
                  "remaining_fraction": 0.25,
                  "reset_time": "2026-12-26T12:00:00Z"
                },
                {
                  "id": "3p-5h",
                  "name": "Five Hour Limit Remaining",
                  "window": "5h",
                  "remaining_fraction": 1
                }
              ]
            }
          ]
        }
      }
    }
    """#

    private static let directCamelJSON = #"{"groups":[{"displayName":"Claude and GPT models","buckets":[{"bucketId":"3p-weekly","displayName":"Weekly Limit Remaining","window":"weekly","resetTime":"2026-11-15T03:13:50Z","remainingFraction":0.75},{"bucketId":"3p-5h","displayName":"Five Hour Limit Remaining","window":"5h","resetTime":"2026-11-08T08:13:50Z","remainingFraction":0.25},{"window":"daily","remainingFraction":0}]}]}"#

    private func screen(_ state: UsageState = .failed(.timeout),
                        windows: [UsageWindow] = []) -> FixedScreen {
        FixedScreen(result: AntigravityScreenResult(state: state, windows: windows))
    }

    private func collector(runner: FakeUsageRunner = FakeUsageRunner(),
                           screen: (any AntigravityUsageScreenReading)? = nil,
                           screenCache: AntigravityUsageScreenCache = AntigravityUsageScreenCache(),
                           clock: MutableUsageClock? = nil,
                           agy: URL? = URL(fileURLWithPath: "/tmp/agy")) -> AntigravityUsageCollector {
        let fixedNow = self.now
        return AntigravityUsageCollector(
            enabled: true, runner: runner,
            screen: screen ?? self.screen(), screenCache: screenCache, home: home,
            agy: agy, workingDirectory: workdir,
            now: { clock?.now() ?? fixedNow })
    }

    private func legacyRunner() -> FakeUsageRunner {
        let runner = FakeUsageRunner()
        runner.respond = { _ in UsageProcessResult(lines: [], outcome: .exited(2)) }
        return runner
    }

    @Test("disabled does no subprocess or screen access")
    func disabled() {
        let runner = FakeUsageRunner()
        let screen = CountingScreen([])
        let disabled = AntigravityUsageCollector(enabled: false, runner: runner, screen: screen, home: home,
                                                 agy: URL(fileURLWithPath: "/tmp/agy"))
        #expect(disabled.collect().isEmpty)
        #expect(runner.requests.isEmpty && screen.readCount == 0)
    }

    @Test("missing agy binary reports cliMissing without running anything")
    func missingCLI() {
        let runner = FakeUsageRunner()
        let screen = CountingScreen([])
        let row = collector(runner: runner, screen: screen, agy: nil).collect().first
        #expect(row?.state == .unavailable(.cliMissing))
        #expect(runner.requests.isEmpty && screen.readCount == 0)
    }

    @Test("parses agy 1.6.1 usage --json envelope including omitted reset_time on untouched bucket")
    func parsesEnvelopeJSON() throws {
        let runner = FakeUsageRunner()
        runner.respond = { _ in UsageProcessResult(lines: [Self.envelopeJSON], outcome: .exited(0)) }
        let screen = CountingScreen([])
        let row = try #require(collector(runner: runner, screen: screen).collect().first)
        #expect(row.state == .ok)
        #expect(screen.readCount == 0)
        #expect(row.windows.count == 4)
        #expect(row.windows.map(\.scope) == [
            "Gemini Models", "Gemini Models",
            "Claude And Gpt Models", "Claude And Gpt Models",
        ])
        #expect(row.windows.map(\.durationMinutes) == [10_080, 300, 10_080, 300])
        #expect(abs(row.windows[0].usedPercent - 4.2) < 0.001)
        #expect(abs(row.windows[1].usedPercent - 25.0) < 0.001)
        #expect(abs(row.windows[2].usedPercent - 75.0) < 0.001)
        #expect(abs(row.windows[3].usedPercent - 0.0) < 0.001)
        #expect(row.windows[0].resetsAt == UsageJSON.resetDateISO("2026-12-26T12:00:00Z"))
        #expect(row.windows[3].resetsAt == nil)

        let req = try #require(runner.requests.first)
        #expect(req.arguments == ["usage", "--json"])
        #expect(req.workingDirectory == workdir)
        #expect(req.stdinLines == nil)
        #expect(req.environment["AGY_CLI_DISABLE_AUTO_UPDATE"] == "true")
        #expect(req.environment["BROWSER"] == "/usr/bin/false")
        #expect(req.classifyStderr != nil)
    }

    @Test("parses direct camelCase groups payload and maps unknown window to .other")
    func parsesDirectCamelJSON() throws {
        let runner = FakeUsageRunner()
        runner.respond = { _ in UsageProcessResult(lines: [Self.directCamelJSON], outcome: .exited(0)) }
        let row = try #require(collector(runner: runner).collect().first)
        #expect(row.state == .ok)
        #expect(row.windows.map(\.scope) == ["Claude And Gpt Models", "Claude And Gpt Models", "Claude And Gpt Models"])
        #expect(row.windows.map(\.durationMinutes) == [10_080, 300, nil])
        #expect(row.windows.map(\.usedPercent) == [25, 75, 100])
        #expect(row.windows[0].resetsAt == UsageJSON.resetDateISO("2026-11-15T03:13:50Z"))
        #expect(row.windows[2].kind == .other)
    }

    @Test("malformed, out-of-range, or empty JSON payloads fail closed as schemaChanged",
          arguments: [
            "",
            "not json at all",
            #"{"status":"SUCCESS","command":{"name":"models","data":{"groups":[]}}}"#,
            #"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[]}}}"#,
            #"{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":1.5}]}]}"#,
            #"{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":-0.1}]}]}"#,
            #"{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.5,"reset_time":"not-a-date"}]}]}"#,
          ])
    func invalidJSONIsSchemaChanged(_ payload: String) {
        let runner = FakeUsageRunner()
        runner.respond = { _ in UsageProcessResult(lines: [payload], outcome: .exited(0)) }
        let row = collector(runner: runner).collect().first
        #expect(row?.state == .unavailable(.schemaChanged))
    }

    @Test("a share a little over the whole is an untouched limit; well over it is a changed format")
    func shareOverTheWhole() {
        func parse(_ share: String) -> AntigravityUsageCLI.ParseResult {
            AntigravityUsageCLI.parse([
                #"{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":\#(share)},"#,
                #"{"window":"5h","remaining_fraction":0.75}]}]}"#,
            ])
        }
        let untouched = AntigravityUsageCLI.ParseResult.windows([
            UsageWindow(scope: "Gemini Models", durationMinutes: 10_080, usedPercent: 0, resetsAt: nil),
            UsageWindow(scope: "Gemini Models", durationMinutes: 300, usedPercent: 25, resetsAt: nil),
        ])
        #expect(parse("1") == untouched)
        #expect(parse("1.0085951089859009") == untouched)
        #expect(parse("1.1") == untouched)
        #expect(parse("1.11") == .state(.unavailable(.schemaChanged)))
        // Percent instead of a share: 5% left must not read as untouched.
        #expect(parse("5") == .state(.unavailable(.schemaChanged)))
    }

    @Test("non-SUCCESS JSON status classifies sign-in, API-key, rate-limit, and unknown errors")
    func jsonErrorStatus() {
        let cases: [(String, UsageState)] = [
            (#"{"status":"ERROR","error":"Please sign in to view account usage."}"#, .unavailable(.noSignIn)),
            (#"{"status":"ERROR","message":"Quota is not available for API key auth"}"#, .notReporting),
            (#"{"status":"FAILED","error":"429 rate limit exceeded"}"#, .failed(.rateLimited)),
            (#"{"status":"ERROR","error":"something brand new"}"#, .unavailable(.schemaChanged)),
        ]
        for (payload, expected) in cases {
            let runner = FakeUsageRunner()
            runner.respond = { _ in UsageProcessResult(lines: [payload], outcome: .exited(1)) }
            let row = collector(runner: runner).collect().first
            #expect(row?.state == expected)
        }
    }

    @Test("stderr classifier maps real agy 1.6.1 signed-out and error messages cleanly")
    func stderrClassification() {
        #expect(AntigravityUsageCLI.classifyStderr(
            "Error: Please sign in to view account usage. Launch the CLI without arguments to sign in."
        ) == .unavailable(.noSignIn))
        #expect(AntigravityUsageCLI.classifyStderr("Error: token expired, please re-authenticate")
                == .unavailable(.signInExpired))
        #expect(AntigravityUsageCLI.classifyStderr("Quota is not available for API key accounts")
                == .notReporting)
        #expect(AntigravityUsageCLI.classifyStderr("Error: 429 Too Many Requests")
                == .failed(.rateLimited))
        #expect(AntigravityUsageCLI.classifyStderr("Error: dial tcp: no such host")
                == .failed(.network))
        // Older agy rejecting unknown subcommand returns nil so collector probes --help and falls back to PTY.
        #expect(AntigravityUsageCLI.classifyStderr(#"Error: unexpected argument "usage"."#) == nil)
        #expect(AntigravityUsageCLI.classifyStderr(#"unknown command "usage""#) == nil)
    }

    @Test("signed-out agy 1.6.1 reports noSignIn immediately without spawning PTY fallback")
    func signedOutDoesNotSpawnPTY() {
        let runner = FakeUsageRunner()
        runner.respond = { _ in
            UsageProcessResult(lines: [], outcome: .exited(1), stderrState: .unavailable(.noSignIn))
        }
        let screen = CountingScreen([.success([UsageWindow(scope: "Gemini Models", durationMinutes: 10_080,
                                                           usedPercent: 10, resetsAt: nil)])])
        let row = collector(runner: runner, screen: screen).collect().first
        #expect(row?.state == .unavailable(.noSignIn))
        #expect(runner.requests.count == 1)
        #expect(screen.readCount == 0)
    }

    @Test("non-zero exit on agy supporting `usage --help` reports refused without spawning PTY")
    func supportedCLIFailureDoesNotSpawnPTY() {
        let runner = FakeUsageRunner()
        runner.respond = { req in
            if req.arguments == AntigravityUsageCLI.helpArguments {
                return UsageProcessResult(lines: [], outcome: .exited(0))
            }
            return UsageProcessResult(lines: [], outcome: .exited(1))
        }
        let screen = CountingScreen([])
        let row = collector(runner: runner, screen: screen).collect().first
        #expect(row?.state == .failed(.refused))
        #expect(runner.requests.map(\.arguments) == [AntigravityUsageCLI.arguments, AntigravityUsageCLI.helpArguments])
        #expect(screen.readCount == 0)
    }

    @Test("process runner outcomes map cleanly",
          arguments: [
            (UsageProcessResult.Outcome.timedOut, UsageState.failed(.timeout)),
            (.cancelled, .failed(.refused)),
            (.outputLimit, .unavailable(.schemaChanged)),
          ])
    func runnerOutcomes(_ outcome: UsageProcessResult.Outcome, _ expected: UsageState) {
        let runner = FakeUsageRunner()
        runner.respond = { _ in UsageProcessResult(lines: [], outcome: outcome) }
        let row = collector(runner: runner).collect().first
        #expect(row?.state == expected)
    }

    @Test("legacy agy fallback re-reads live so an account switch or sign-out never publishes cached quota")
    func legacyScreenFallbackAlwaysReadsLive() {
        let accountA = UsageWindow(scope: "Claude And Gpt Models", durationMinutes: 10_080,
                                   usedPercent: 10, resetsAt: nil)
        let accountB = UsageWindow(scope: "Claude And Gpt Models", durationMinutes: 10_080,
                                   usedPercent: 65, resetsAt: nil)
        let screen = CountingScreen([
            .success([accountA]),
            .success([accountB]),
            .failure(.unavailable(.noSignIn)),
        ])
        let clock = MutableUsageClock(now)
        let c = collector(runner: legacyRunner(), screen: screen,
                          screenCache: AntigravityUsageScreenCache(), clock: clock)

        let first = c.collect().first
        #expect(first?.state == .ok)
        #expect(first?.windows.first?.usedPercent == 10)
        #expect(screen.readCount == 1)

        clock.advance(60)
        let afterSwitch = c.collect().first
        #expect(screen.readCount == 2)
        #expect(afterSwitch?.state == .ok)
        #expect(afterSwitch?.windows.first?.usedPercent == 65)
        #expect(afterSwitch?.readAt == now.addingTimeInterval(60))

        clock.advance(60)
        let afterSignOut = c.collect().first
        #expect(screen.readCount == 3)
        #expect(afterSignOut?.state == .unavailable(.noSignIn))
        #expect(afterSignOut?.windows.isEmpty == true)
    }

    @Test("legacy screen failure backoff stays below the verified age limit")
    func screenCacheIntervalBelowVerifiedAge() {
        #expect(AntigravityUsageScreenCache.minimumInterval < UsagePresentations.verifiedAgeLimit)
    }

    @Test("a failed legacy screen read is not retried within nine minutes")
    func failedScreenReadThrottle() {
        let window = UsageWindow(scope: "Gemini Models", durationMinutes: 10_080,
                                 usedPercent: 5, resetsAt: nil)
        let screen = CountingScreen([
            .failure(.failed(.timeout)),
            .success([window]),
        ])
        let clock = MutableUsageClock(now)
        let c = collector(runner: legacyRunner(), screen: screen,
                          screenCache: AntigravityUsageScreenCache(), clock: clock)

        #expect(c.collect().first?.state == .failed(.timeout))
        clock.advance(8 * 60 + 59)
        #expect(c.collect().first?.state == .failed(.timeout))
        #expect(screen.readCount == 1)
        clock.advance(2)
        let retried = c.collect().first
        #expect(retried?.state == .ok)
        #expect(screen.readCount == 2)
        #expect(retried?.windows.first?.usedPercent == 5)
    }

    /// The details say when the last try was and why it failed: no try is made in these nine minutes.
    @Test("until the legacy screen is read again, the failed read is reported as it was")
    func failedScreenReadIsReportedAsItWas() {
        let clock = MutableUsageClock(now), cache = AntigravityUsageScreenCache()
        let c = collector(runner: legacyRunner(), screen: CountingScreen([.failure(.unavailable(.schemaChanged))]),
                          screenCache: cache, clock: clock)
        let failed = c.collect()
        #expect(failed.map(\.state) == [.unavailable(.schemaChanged)] && failed.map(\.readAt) == [now])
        clock.advance(300)
        #expect(c.collect() == failed)
        // A clock set back does not keep the screen unread until it catches up.
        #expect(cache.waiting(at: now) != nil && cache.waiting(at: now.addingTimeInterval(-1)) == nil)
        // Turned off and on again: nothing is left to report.
        cache.clear()
        #expect(cache.waiting(at: clock.now()) == nil)
    }

    @Test("legacy trust dialog receives no input and reports schemaChanged")
    func trustPromptReceivesNoInput() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-trust-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let inputFile = directory.appendingPathComponent("input")
        let readyFile = directory.appendingPathComponent("ready")
        let goFile = directory.appendingPathComponent("go")
        let executable = directory.appendingPathComponent("agy")
        let script = """
        #!/bin/sh
        stty -echo -icanon -isig
        : > '\(inputFile.path)'
        (
          sleep 0.1
          : > '\(readyFile.path)'
          while [ ! -f '\(goFile.path)' ]; do :; done
          printf 'Do you trust the contents of this project?\\n> Yes, I trust this folder\\n> No, exit\\n'
        ) &
        writer=$!
        dd bs=1 of='\(inputFile.path)' 2>/dev/null
        wait "$writer"
        """
        try Data(script.utf8).write(to: executable)
        #expect(chmod(executable.path, mode_t(0o700)) == 0)

        let ptyTiming = AntigravityPTYTiming(
            promptQuiet: 0.05, promptTimeout: 15, commandPause: 0.05,
            screenQuiet: 0.05, screenTimeout: 1.5, totalTimeout: 24,
            interruptInterval: 0.01, terminateGrace: 0.1, killGrace: 0.1)
        let screen = AntigravityUsageScreen(runner: SystemAntigravityPTYRunner(timing: ptyTiming))
        let c = collector(runner: legacyRunner(), screen: screen, agy: executable)
        let task = Task.detached { c.collect().first }
        let deadline = Date().addingTimeInterval(6)
        while !FileManager.default.fileExists(atPath: readyFile.path) && Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(FileManager.default.fileExists(atPath: readyFile.path))
        try Data().write(to: goFile)

        let row = try #require(await task.value)
        #expect(row.state == .unavailable(.schemaChanged))
        #expect(row.windows.isEmpty)
        #expect(try Data(contentsOf: inputFile).isEmpty)
    }

    @Test("the same window has one scope on both read paths (audit B-09)")
    func theSameWindowHasOneScopeOnBothPaths() {
        #expect(AntigravityScope.canonical("Gemini Models") == "Gemini Models")
        #expect(AntigravityScope.canonical("gemini models") == "Gemini Models")
        #expect(AntigravityScope.canonical("GEMINI MODELS") == "Gemini Models")
        #expect(AntigravityScope.canonical("claude and gpt models") == "Claude And Gpt Models")
    }

    @Test func pinsSavedUnderTheAPISpellingKeepMatching() {
        let settings = SwitcherSettings(usagePins: [
            "antigravity:current/weekly/Claude and GPT models",
            "antigravity:current/weekly/Claude And Gpt Models",
            "codex:a/weekly/",
        ])
        #expect(settings.effectiveUsagePins == ["antigravity:current/weekly/Claude And Gpt Models", "codex:a/weekly/"])
        #expect(AntigravityScope.canonicalKey("antigravity:current/weekly/gemini models")
            == "antigravity:current/weekly/Gemini Models")
        #expect(AntigravityScope.canonicalKey("antigravity:current/weekly/") == "antigravity:current/weekly/")
        #expect(AntigravityScope.canonicalKey("cursor:cursor/monthly/Other Models") == "cursor:cursor/monthly/Other Models")
    }

    @Test("snapshot never contains conversation_id or stderr text")
    func snapshotPrivacy() throws {
        let runner = FakeUsageRunner()
        runner.respond = { _ in UsageProcessResult(lines: [Self.envelopeJSON], outcome: .exited(0)) }
        let row = try #require(collector(runner: runner).collect().first)
        let data = try JSONEncoder().encode(UsageSnapshot(usages: [row], generatedAt: now, showEmails: true))
        let json = String(decoding: data, as: UTF8.self)
        for value in ["conv-123", "user@example.com"] {
            #expect(!json.contains(value))
        }
    }
}

@Suite("Antigravity PTY cleanup", .serialized)
struct AntigravityPTYTests {
    private func script(contents: String) throws -> (URL, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-pty-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let executable = directory.appendingPathComponent("agy")
        try Data(contents.utf8).write(to: executable)
        #expect(chmod(executable.path, mode_t(0o700)) == 0)
        return (directory, executable)
    }

    private func timing(promptQuiet: TimeInterval = 0.05,
                        promptTimeout: TimeInterval = 0.3) -> AntigravityPTYTiming {
        AntigravityPTYTiming(promptQuiet: promptQuiet, promptTimeout: promptTimeout,
                             commandPause: 0.01, screenQuiet: 0.05, screenTimeout: 0.2,
                             totalTimeout: 1, interruptInterval: 0.01,
                             terminateGrace: 0.1, killGrace: 0.1)
    }

    /// agy is started with fork: its child must not keep this app's other descriptors (another
    /// collector's pipe, a log file) open, the way posix_spawn's CLOEXEC_DEFAULT keeps every other
    /// vendor tool from doing (audit N-09).
    @Test func agyInheritsNoDescriptorOfThisApp() throws {
        let (directory, executable) = try script(contents:
            "#!/bin/sh\nif { : >&\"$LEAK_FD\"; } 2>/dev/null; then echo leaked; else echo clean; fi > \"$OUT\"\n")
        defer { try? FileManager.default.removeItem(at: directory) }
        var fds: [Int32] = [0, 0]
        try #require(pipe(&fds) == 0)   // no CLOEXEC, like a Pipe() another read just made
        defer { close(fds[0]); close(fds[1]) }
        // Probed at a number the probing shell never uses itself: it saves descriptors from 10 up while
        // redirecting and keeps its script on 255, so a low pipe number could look leaked.
        let leak = fcntl(fds[1], F_DUPFD, 200)
        try #require(leak >= 200 && leak < 255)
        defer { close(leak) }
        let out = directory.appendingPathComponent("out")
        let environment = ["PATH": "/usr/bin:/bin", "LEAK_FD": String(leak), "OUT": out.path]
        _ = SystemAntigravityPTYRunner(timing: timing()).run(
            executable: executable, workingDirectory: directory, environment: environment)
        #expect(try String(contentsOf: out, encoding: .utf8) == "clean\n")
    }

    @Test("flooding fake agy without a prompt is reaped without a zombie")
    func timeoutAndReap() throws {
        let (directory, executable) = try script(contents:
            "#!/bin/sh\ntrap '' INT TERM\nwhile :; do printf x; done\n")
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = SystemAntigravityPTYRunner(timing: timing()).run(
            executable: executable, workingDirectory: directory, environment: [:])
        #expect(result.outcome == .promptNotReady)
        let pid = try #require(result.childPID)
        var status: Int32 = 0
        #expect(waitpid(pid, &status, WNOHANG) == -1)
        #expect(errno == ECHILD)
    }

    @Test func enterIsWithheldWhenTheEchoIsNoLongerOnScreen() throws {
        // The echo is replaced by a modal before Enter is written (audit B-09): the sink
        // receives the typed command but never 0x0d.
        let (directory, executable) = try script(contents:
            "#!/bin/sh\nstty -echo -icanon -isig -icrnl\nprintf '? for shortcuts\n'\n"
            // The overlay moves up onto the echo row and erases it, so the echo is really gone.
            + "(sleep 0.05; printf '> /usage\n'; sleep 0.4; printf '\\033[1A\\r\\033[2Kmenu overlay — pick a number: '\n) &\n"
            + "dd bs=1 of=\"$INPUT_FILE\" 2>/dev/null\n")
        defer { try? FileManager.default.removeItem(at: directory) }
        let inputFile = directory.appendingPathComponent("input")
        try Data().write(to: inputFile)
        var environment = ProcessInfo.processInfo.environment
        environment["INPUT_FILE"] = inputFile.path
        var t = timing(promptQuiet: 0.05, promptTimeout: 0.5)
        t.commandPause = 0.8; t.totalTimeout = 4; t.screenTimeout = 0.3
        let result = SystemAntigravityPTYRunner(timing: t).run(
            executable: executable, workingDirectory: directory, environment: environment)
        let received = try Data(contentsOf: inputFile)
        #expect(!received.contains(0x0d))
        #expect(result.outcome != .completed)
    }

    @Test func enterNeedsTheExactCommandRow() throws {
        // `> /usage-report` is not `/usage` — Enter must not go in (audit B-09).
        let (directory, executable) = try script(contents:
            "#!/bin/sh\nstty -echo -icanon -isig\nprintf '? for shortcuts\n> /usage-report\n'\n"
            + "dd bs=1 of=\"$INPUT_FILE\" 2>/dev/null\n")
        defer { try? FileManager.default.removeItem(at: directory) }
        let inputFile = directory.appendingPathComponent("input")
        try Data().write(to: inputFile)
        var environment = ProcessInfo.processInfo.environment
        environment["INPUT_FILE"] = inputFile.path
        var t = timing(promptQuiet: 0.05, promptTimeout: 0.5)
        t.commandPause = 0.3; t.totalTimeout = 3
        let result = SystemAntigravityPTYRunner(timing: t).run(
            executable: executable, workingDirectory: directory, environment: environment)
        #expect(result.outcome == .promptNotReady)
        let received = try Data(contentsOf: inputFile)
        #expect(!received.contains(0x0d))
    }

    @Test func teardownSendsNoKeysIntoAnUnknownScreen() throws {
        // No main prompt marker: teardown uses signals only — no ESC or Ctrl-C in the sink.
        let (directory, executable) = try script(contents:
            "#!/bin/sh\nstty -echo -icanon -isig\ntrap '' INT TERM\n"
            + "printf 'something entirely else\n'\n"
            + "dd bs=1 of=\"$INPUT_FILE\" 2>/dev/null\n")
        defer { try? FileManager.default.removeItem(at: directory) }
        let inputFile = directory.appendingPathComponent("input")
        try Data().write(to: inputFile)
        var environment = ProcessInfo.processInfo.environment
        environment["INPUT_FILE"] = inputFile.path
        let result = SystemAntigravityPTYRunner(timing: timing()).run(
            executable: executable, workingDirectory: directory, environment: environment)
        let received = try Data(contentsOf: inputFile)
        #expect(!received.contains(0x1b))
        #expect(!received.contains(0x03))
        _ = result
    }

    @Test("the real capture completes through the live PTY flow (audit B-09)")
    func liveCaptureFlow() throws {
        // The redacted agy capture replayed as a real child: prompt, `/usage` echo and quota
        // screen all come from the bytes; Enter is written and the screen path wins.
        let capture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/Antigravity/agy-usage-raw.bin")
        // Staged replay: the prompt and /usage echo are emitted plainly (the capture's own
        // echo frames are transient), then the capture's quota region (bytes 3909-6809,
        // before the teardown repaint) plays the real screen.
        let (directory, executable) = try script(contents:
            "#!/bin/sh\nstty -echo -icanon -isig -icrnl\n"
            + "printf '? for shortcuts\n'\n"
            + "dd bs=1 count=6 of=\"$INPUT_FILE\" 2>/dev/null\n"
            + "printf '> /usage\n'\n"
            + "dd bs=1 count=1 of=\"$INPUT_FILE\" conv=notrunc 2>/dev/null\n"
            + "tail -c +3909 \"$CAPTURE_FILE\" | head -c 2900\n"
            + "dd bs=1 of=/dev/null 2>/dev/null\n")
        defer { try? FileManager.default.removeItem(at: directory) }
        let inputFile = directory.appendingPathComponent("input")
        try Data().write(to: inputFile)
        var environment = ProcessInfo.processInfo.environment
        environment["INPUT_FILE"] = inputFile.path
        environment["CAPTURE_FILE"] = capture.path
        var t = timing(promptQuiet: 0.1, promptTimeout: 2)
        t.commandPause = 0.5; t.screenTimeout = 1; t.totalTimeout = 8
        let result = SystemAntigravityPTYRunner(timing: t).run(
            executable: executable, workingDirectory: directory, environment: environment)
        #expect(result.outcome == .completed)
        let windows = try #require(AntigravityUsageScreen.parse(result.output, now: Date()))
        #expect(windows.count == 5)
        let received = try Data(contentsOf: inputFile)
        #expect(received.contains(0x0d)) // Enter actually reached the child
    }

    @Test("agy 1.5.27's real screens, model notice included, complete through the live PTY flow")
    func liveCaptureFlow1527() throws {
        // Replayed in the three stages the capture was taken in: the start screen up to the
        // prompt, the screens drawn while `/usage` is typed (the command menu), and the quota
        // screen after Enter. Before the fix the notice's "⚠"/"⎿" rows withheld Enter.
        // `-opost`: agy runs the terminal raw, so its bare line feeds must not become CR LF.
        let capture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/Antigravity/agy-1.5.27-usage-raw.bin")
        let (directory, executable) = try script(contents:
            "#!/bin/sh\nstty -echo -icanon -isig -icrnl -opost\n"
            + "head -c 6010 \"$CAPTURE_FILE\"\n"
            + "dd bs=1 count=6 of=\"$INPUT_FILE\" 2>/dev/null\n"
            + "tail -c +6011 \"$CAPTURE_FILE\" | head -c 1336\n"
            + "dd bs=1 count=1 of=\"$INPUT_FILE\" conv=notrunc 2>/dev/null\n"
            + "tail -c +7347 \"$CAPTURE_FILE\"\n"
            + "dd bs=1 of=/dev/null 2>/dev/null\n")
        defer { try? FileManager.default.removeItem(at: directory) }
        let inputFile = directory.appendingPathComponent("input")
        try Data().write(to: inputFile)
        var environment = ProcessInfo.processInfo.environment
        environment["INPUT_FILE"] = inputFile.path
        environment["CAPTURE_FILE"] = capture.path
        var t = timing(promptQuiet: 0.1, promptTimeout: 2)
        t.commandPause = 0.5; t.screenTimeout = 1; t.totalTimeout = 8
        let result = SystemAntigravityPTYRunner(timing: t).run(
            executable: executable, workingDirectory: directory, environment: environment)
        #expect(result.outcome == .completed)
        let windows = try #require(AntigravityUsageScreen.parse(result.output, now: Date()))
        #expect(windows.count == 4)
        let received = try Data(contentsOf: inputFile)
        #expect(received.contains(0x0d)) // Enter actually reached the child
    }

    @Test("missing input marker never types the usage command")
    func missingPromptMarker() throws {
        let (directory, executable) = try script(contents:
            "#!/bin/sh\nstty -echo -icanon -isig\nprintf 'loading\\n'\n"
            + "dd bs=1 of=\"$INPUT_FILE\" 2>/dev/null\n")
        defer { try? FileManager.default.removeItem(at: directory) }
        let inputFile = directory.appendingPathComponent("input")
        // Create the sink up front: the runner may kill the child before its
        // first `: > "$INPUT_FILE"` executes; the read must not race child startup.
        try Data().write(to: inputFile)
        var environment = ProcessInfo.processInfo.environment
        environment["INPUT_FILE"] = inputFile.path
        var shortTiming = timing(promptQuiet: 0.05, promptTimeout: 0.9)
        shortTiming.totalTimeout = 9
        let result = SystemAntigravityPTYRunner(timing: shortTiming).run(
            executable: executable, workingDirectory: directory, environment: environment)
        #expect(result.outcome == .promptNotReady)
        let received = try Data(contentsOf: inputFile)
        #expect(received.isEmpty)
    }

    @Test("Enter is withheld when the typed usage command is not rendered")
    func usageEchoRequired() throws {
        let (directory, executable) = try script(contents:
            "#!/bin/sh\nstty -echo -icanon -isig\nprintf '? for shortcuts\\n> '\n"
            + "dd bs=1 of=\"$INPUT_FILE\" 2>/dev/null\n")
        defer { try? FileManager.default.removeItem(at: directory) }
        let inputFile = directory.appendingPathComponent("input")
        try Data().write(to: inputFile)
        var environment = ProcessInfo.processInfo.environment
        environment["INPUT_FILE"] = inputFile.path
        let ptyTiming = AntigravityPTYTiming(
            promptQuiet: 0.05, promptTimeout: 3, commandPause: 0.5,
            screenQuiet: 0.05, screenTimeout: 1.5, totalTimeout: 15,
            interruptInterval: 0.01, terminateGrace: 0.1, killGrace: 0.1)
        let result = SystemAntigravityPTYRunner(timing: ptyTiming).run(
            executable: executable, workingDirectory: directory, environment: environment)
        #expect(result.outcome == .promptNotReady)
        let received = try Data(contentsOf: inputFile)
        #expect(String(decoding: received, as: UTF8.self).contains("/usage"))
        #expect(!received.contains(0x0d))
    }

    @Test("safe main prompt accepts usage only after its input is visible")
    func safePrompt() throws {
        let (directory, executable) = try script(contents:
            "#!/bin/sh\nprintf '? for shortcuts\\n> '\n"
            + "IFS= read -r command\n"
            + "if [ \"$command\" = \"/usage\" ]; then "
            + "printf '\\r\\nModels & Quota\\nGEMINI MODELS\\nWeekly Limit Remaining\\n[████] 100.00%%\\n'; fi\n"
            + "while :; do :; done\n")
        defer { try? FileManager.default.removeItem(at: directory) }
        let ptyTiming = AntigravityPTYTiming(
            promptQuiet: 0.05, promptTimeout: 3, commandPause: 0.5,
            screenQuiet: 0.05, screenTimeout: 3, totalTimeout: 24,
            interruptInterval: 0.01, terminateGrace: 0.1, killGrace: 0.1)
        let screen = AntigravityUsageScreen(runner: SystemAntigravityPTYRunner(timing: ptyTiming))
        let result = screen.read(executable: executable, now: Date())
        #expect(result.state == .ok)
        try #require(result.windows.count == 1)
        #expect(result.windows[0].usedPercent == 0)
    }

    @Test("cancellation terminates and reaps fake agy promptly")
    func cancellation() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-pty-cancel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let pidFile = directory.appendingPathComponent("pid")
        let contents = "#!/bin/sh\nprintf '%s\\n' \"$$\" > \"\(pidFile.path)\"\nprintf 'ready\\n'\nwhile :; do :; done\n"
        let executable = directory.appendingPathComponent("agy")
        try Data(contents.utf8).write(to: executable)
        #expect(chmod(executable.path, mode_t(0o700)) == 0)
        var cancellationTiming = timing(promptQuiet: 2, promptTimeout: 30)
        cancellationTiming.totalTimeout = 40
        let runner = SystemAntigravityPTYRunner(timing: cancellationTiming)
        let task = Task.detached {
            runner.run(executable: executable, workingDirectory: directory, environment: [:])
        }
        let deadline = Date().addingTimeInterval(2)
        while !FileManager.default.fileExists(atPath: pidFile.path) && Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(FileManager.default.fileExists(atPath: pidFile.path))
        task.cancel()
        let result = await task.value
        #expect(result.outcome == .cancelled)
        let pid = try #require(result.childPID)
        var status: Int32 = 0
        #expect(waitpid(pid, &status, WNOHANG) == -1)
        #expect(errno == ECHILD)
    }
}

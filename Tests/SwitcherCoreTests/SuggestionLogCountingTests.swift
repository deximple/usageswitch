import Foundation
import Testing
@testable import SwitcherCore

/// Each response is counted once, wherever it was copied and whoever wrote it, and stays gone once deleted.
@Suite("Suggestion log counting")
struct SuggestionLogCountingTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// One Claude config folder and the app's own store, in a folder of their own.
    private struct Place {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var env: SwitcherEnvironment {
            SwitcherEnvironment(home: root, claudeAppURL: root.appendingPathComponent("Claude.app"),
                                claudeUserData: root.appendingPathComponent("Claude"),
                                claudeLogsDir: root.appendingPathComponent("Logs"),
                                launchAgentsDir: root.appendingPathComponent("Agents"),
                                storeDir: root.appendingPathComponent("store"))
        }
        var claude: SuggestionLogRoot {
            SuggestionLogRoot(provider: .claude, accountRef: "cli", directory: root.appendingPathComponent("config"))
        }
        var codex: SuggestionLogRoot {
            SuggestionLogRoot(provider: .codex, accountRef: "standard", directory: root.appendingPathComponent("codex"))
        }
        var store: URL { env.storeDir.appendingPathComponent("suggestion") }
        var cursors: URL { store.appendingPathComponent("log-cursors.json") }

        func reader(budget: Int = SuggestionLogReader.maximumReadBytes) -> SuggestionLogReader {
            SuggestionLogReader(env: env, fs: SafeFS(env: env), catalog: nil, readBudget: budget)
        }

        /// - Parameter unfinished: the start of one more line, with no end to it.
        func write(_ lines: [String], unfinished: String = "", to path: String, modifiedAt: Date) throws {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data((lines.joined(separator: "\n") + "\n" + unfinished).utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: modifiedAt], ofItemAtPath: url.path)
        }

        func countedLists() -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: store.path)) ?? []).filter { $0.hasPrefix("seen-") }
        }

        /// The store as 2.6.x left it: no version, no list, no word on how long a cache is kept.
        func makeOld() throws {
            var state = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: cursors)) as? [String: Any])
            state["version"] = nil
            try JSONSerialization.data(withJSONObject: state).write(to: cursors)
            for name in countedLists() { try FileManager.default.removeItem(at: store.appendingPathComponent(name)) }
            for name in try FileManager.default.contentsOfDirectory(atPath: store.path) where name.hasPrefix("log-usage-") {
                let file = store.appendingPathComponent(name)
                let old = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map { line -> String in
                    var record = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
                    record["cachedCreation1hTokens"] = nil
                    return String(decoding: try JSONSerialization.data(withJSONObject: record), as: UTF8.self)
                }
                try Data((old.joined(separator: "\n") + "\n").utf8).write(to: file)
            }
        }
    }

    private func with(_ body: (Place) throws -> Void) throws {
        let place = Place()
        defer { try? FileManager.default.removeItem(at: place.root) }
        try body(place)
    }

    private func at(_ seconds: TimeInterval) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: now + seconds)
    }

    private func response(_ id: String, _ input: Int, at seconds: TimeInterval = -9000, effort: String = "high",
                          model: String = "claude-fable-5-1") -> String {
        #"{"type":"assistant","requestId":"r-\#(id)","timestamp":"\#(at(seconds))","effort":"\#(effort)","message":{"id":"\#(id)","model":"\#(model)","usage":{"input_tokens":\#(input),"output_tokens":0}}}"#
    }

    private func turn(_ input: Int, at seconds: TimeInterval = -9000) -> [String] {
        [#"{"type":"turn_context","timestamp":"\#(at(seconds))","payload":{"model":"gpt-5.6","effort":"high"}}"#,
         #"{"type":"event_msg","timestamp":"\#(at(seconds))","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":\#(input),"output_tokens":1}}}}"#]
    }

    /// Responses and input tokens counted for one tool in the last 35 days.
    private func counted(_ reader: SuggestionLogReader, _ provider: UsageProvider = .claude,
                         after seconds: TimeInterval = 0) -> [Int64] {
        let records = reader.recentRecords(now: now + seconds, days: 35).filter { $0.provider == provider }
        return [Int64(records.reduce(0) { $0 + $1.turns }), records.reduce(0) { $0 + $1.inputTokens }]
    }

    /// Three responses, the first two copied into a resumed conversation, four by the agents it started,
    /// and a line the tool made up. The files are met in either order.
    @Test(arguments: [(-9000.0, -7000.0), (-7000.0, -9000.0)])
    func aResumedConversationAndItsAgentsAreCountedOnce(_ first: Double, _ second: Double) throws {
        try with { place in
            let start = [response("a", 10), response("b", 20)], project = "config/projects/p/"
            try place.write(start, to: project + "one.jsonl", modifiedAt: now + first)
            try place.write(start + [response("c", 40)], to: project + "two.jsonl", modifiedAt: now + second)
            try place.write([response("d", 80, effort: "max")], to: project + "two/subagents/agent-1.jsonl",
                            modifiedAt: now - 8000)
            try place.write([response("e", 160, effort: "max"), response("f", 1, effort: "max"),
                             response("g", 1, effort: "max")],
                            to: project + "two/subagents/workflows/run/agent-2.jsonl", modifiedAt: now - 8000)
            try place.write([response("s", 999, model: "<synthetic>")], to: project + "three.jsonl",
                            modifiedAt: now - 8000)
            let reader = place.reader()
            _ = reader.read(roots: [place.claude], now: now)
            #expect(counted(reader) == [7, 312])
            // The Guide's "what you mostly use" is about the conversation, not the agents it started.
            #expect(reader.recentSummary(now: now).values.map(\.effort) == ["high"])
            _ = reader.read(roots: [place.claude], now: now + 300)
            let restarted = place.reader()
            _ = restarted.read(roots: [place.claude], now: now + 600)
            #expect(counted(restarted) == [7, 312])
        }
    }

    /// The same response with its numbers taken out. In a copy, what the cache kept is still broken down beside them.
    private func emptied(_ id: String, cache: String? = nil) -> String {
        guard let cache else { return response(id, 0) }
        return response(id, 0).replacingOccurrences(of: #""output_tokens":0"#,
            with: #""output_tokens":0,"cache_creation":{"ephemeral_\#(cache)_input_tokens":7}"#)
    }

    /// Compacted, a conversation can go on in a file that starts with copies whose numbers are all zero. The response
    /// keeps its own and is one turn, whichever file is met first and wherever the copy stands.
    @Test(arguments: [(-9000.0, -7000.0), (-7000.0, -9000.0)])
    func aCopyWithoutItsNumbersDoesNotReplaceThem(_ first: Double, _ second: Double) throws {
        try with { place in
            let project = "config/projects/p/"
            // One number is enough to be the response itself: these are in both files and count once.
            let whole = ["cache_read_input_tokens", "cache_creation_input_tokens", "output_tokens"].map {
                response($0, 0).replacingOccurrences(of: #""output_tokens":0"#, with: #""\#($0)":7"#)
            }
            try place.write([response("a", 10), response("b", 20)] + whole, to: project + "one.jsonl", modifiedAt: now + first)
            try place.write([emptied("a", cache: "1h"), emptied("b", cache: "5m")] + whole + [response("c", 40)],
                            to: project + "two.jsonl", modifiedAt: now + second)
            // In one file, right behind the response and further down.
            try place.write([response("d", 80), emptied("d"), response("e", 160), emptied("d")],
                            to: project + "three.jsonl", modifiedAt: now - 8000)
            let reader = place.reader()
            _ = reader.read(roots: [place.claude], now: now)
            #expect(counted(reader) == [8, 310])
        }
    }

    /// A copy with nothing of the cache beside its zeros looks like a service that reports no numbers. Met first it is a
    /// turn of its own, and the response still brings its numbers, whichever they are.
    @Test(arguments: ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens", "output_tokens"])
    func aBareCopyDoesNotStandForTheResponse(number: String) throws {
        try with { place in
            let whole = response("a", 0).replacingOccurrences(of: #""input_tokens":0,"output_tokens":0"#, with: #""\#(number)":7"#)
            try place.write([whole], to: "config/projects/p/one.jsonl", modifiedAt: now - 8000)
            try place.write([emptied("a")], to: "config/projects/p/two.jsonl", modifiedAt: now - 7000)
            let reader = place.reader()
            _ = reader.read(roots: [place.claude], now: now)
            _ = reader.read(roots: [place.claude], now: now + 300)
            var tokens: Int64 = 0, turns = 0
            for record in reader.recentRecords(now: now) {
                tokens += record.inputTokens + record.cachedInputTokens
                tokens += (record.cachedCreationTokens ?? 0) + record.outputTokens
                turns += record.turns
            }
            #expect(tokens == 7)
            #expect(turns == 2)
        }
    }

    /// Some services never report tokens, and some lines have no ID: every line is all zeros, and the Guide still knows
    /// what is used.
    @Test func responsesWithoutNumbersStillCountAsTurns() throws {
        try with { place in
            let start = [emptied("a"), emptied("a"), emptied("b")]
            // Without an ID: before any response, and right behind one.
            try place.write([emptied("")] + start + [emptied("")], to: "config/projects/p/one.jsonl", modifiedAt: now - 8000)
            let reader = place.reader()
            _ = reader.read(roots: [place.claude], now: now)
            #expect(counted(reader) == [4, 0])
            #expect(reader.recentSummary(now: now).values.map(\.effort) == ["high"])
            // Resumed, they are copied like any other and still count once.
            try place.write(start + [emptied("c")], to: "config/projects/p/two.jsonl", modifiedAt: now - 7000)
            let restarted = place.reader()
            _ = restarted.read(roots: [place.claude], now: now + 300)
            #expect(counted(restarted) == [5, 0])
        }
    }

    /// A forked agent's log starts with a copy of the response that started it, up to the first line addressed to the
    /// agent. The conversation is quiet while the agent works, so the copy is met first; it stays the person's.
    @Test(arguments: [SuggestionLogReader.maximumReadBytes, 300])
    func aForkDoesNotTakeTheResponseThatStartedIt(budget: Int) throws {
        try with { place in
            let project = "config/projects/p/", pad = String(repeating: "x", count: 150)
            let head = #"{"type":"fork-context-ref","agentId":"1","contextLength":9,"parentLastUuid":"\#(pad)"}"#
            // In a conversation's own log that line would mean nothing.
            try place.write([head, response("a", 10), response("b", 20)], to: project + "one.jsonl", modifiedAt: now - 60)
            try place.write([head, response("b", 20), response("b", 20),
                             #"{"type":"user","timestamp":"\#(at(-9000))","message":{"role":"user","content":"\#(pad)"}}"#,
                             response("d", 80, effort: "max")],
                            to: project + "one/subagents/agent-1.jsonl", modifiedAt: now - 30)
            let reader = place.reader(budget: budget)
            var passes = 0
            while passes < 12, reader.read(roots: [place.claude], now: now).pendingBytes > 0 || passes == 0 { passes += 1 }
            _ = reader.read(roots: [place.claude], now: now + 1000)
            let records = reader.recentRecords(now: now)
            func share(_ helper: Bool?) -> [Int64] {
                let own = records.filter { $0.helper == helper }
                return [Int64(own.reduce(0) { $0 + $1.turns }), own.reduce(0) { $0 + $1.inputTokens }]
            }
            #expect(share(nil) == [2, 30] && share(true) == [1, 80])
        }
    }

    /// Resumed a month later, the copy's file is new and the first one's is long out of reach: the list alone
    /// says the responses were counted, whether the app ran on or was started again. The totals are in the archive by
    /// then; one that cannot be looked at for a pass is not an empty one.
    @Test(arguments: [false, true], [false, true])
    func aCopyMetWeeksLaterIsNotCountedAgain(restarted: Bool, archiveShut: Bool) throws {
        try with { place in
            let start = [response("a", 10), response("b", 20)], later = 34 * 86_400.0
            try place.write(start, to: "config/projects/p/one.jsonl", modifiedAt: now - 8000)
            let first = place.reader()
            _ = first.read(roots: [place.claude], now: now)
            try place.write(start + [response("c", 40, at: later - 9000)], to: "config/projects/p/two.jsonl",
                            modifiedAt: now + later - 8000)
            let reader = restarted ? place.reader() : first, archive = place.store.appendingPathComponent("archive").path
            _ = reader.read(roots: [], now: now + later - 600)
            #expect(try FileManager.default.contentsOfDirectory(atPath: archive).count == 1)
            if archiveShut { try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: archive) }
            _ = reader.read(roots: [place.claude], now: now + later)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: archive)
            #expect(counted(reader, after: later) == [3, 70])
        }
    }

    /// Without the list a copy would be counted again, so Claude's logs wait until it can be read. Codex has no use
    /// for it and is counted all the while: the spend on the API tab is made from its logs.
    @Test func aListThatCannotBeReadHoldsBackClaudeAlone() throws {
        try with { place in
            try place.write([response("a", 10), response("b", 20, at: -60)], to: "config/projects/p/one.jsonl", modifiedAt: now - 60)
            _ = place.reader().read(roots: [place.claude, place.codex], now: now)
            try place.write([response("a", 10), response("c", 40)], to: "config/projects/p/two.jsonl", modifiedAt: now - 7000)
            try place.write(turn(500), to: "codex/sessions/2027/01/rollout-1.jsonl", modifiedAt: now - 8000)
            let list = place.store.appendingPathComponent(try #require(place.countedLists().first)).path
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: list)
            let reader = place.reader()
            let pass = reader.read(roots: [place.claude, place.codex], now: now + 1000)
            #expect(!pass.failed && pass.pendingAccounts.map(\.provider) == [.claude])
            #expect(counted(reader) == [1, 10] && counted(reader, .codex) == [1, 500])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: list)
            _ = reader.read(roots: [place.claude, place.codex], now: now + 1300)
            #expect(counted(reader) == [3, 70] && counted(reader, .codex) == [1, 500])
        }
    }

    /// The last response of a log is counted once the file has been quiet for ten minutes, in a later pass. It is
    /// still the agent's then, and so is one the tool wrote without an ID.
    @Test func anAgentsLastResponseIsStillTheAgents() throws {
        try with { place in
            let bare = response("x", 5, effort: "max").replacingOccurrences(of: #""id":"x","#, with: "")
            try place.write([response("s", 1, model: "<synthetic>")], to: "config/projects/p/one.jsonl", modifiedAt: now - 60)
            try place.write([bare, response("a", 10, effort: "max")],
                            to: "config/projects/p/one/subagents/agent-1.jsonl", modifiedAt: now - 60)
            let reader = place.reader()
            _ = reader.read(roots: [place.claude], now: now)
            #expect(counted(reader) == [1, 5])
            _ = reader.read(roots: [place.claude], now: now + 700)
            #expect(counted(reader) == [2, 15])
            #expect(reader.recentRecords(now: now).map(\.helper) == [true, true])
            #expect(reader.recentSummary(now: now).isEmpty)
        }
    }

    /// A link in the place of a folder on the way leads somewhere the app never said it reads.
    @Test(arguments: [("two", [1, 10]), ("two/subagents", [1, 10]), ("two/subagents/workflows", [2, 11]),
                      ("two/subagents/workflows/run", [2, 11])] as [(String, [Int64])])
    func aLinkOnTheWayToAnAgentsLogIsNotFollowed(_ linked: String, _ expected: [Int64]) throws {
        try with { place in
            let project = "config/projects/p/"
            try place.write([response("a", 10)], to: project + "two.jsonl", modifiedAt: now - 8000)
            for folder in ["two/subagents", "two/subagents/workflows/run"] {
                try place.write([response(folder, 1)], to: project + folder + "/agent-1.jsonl", modifiedAt: now - 8000)
            }
            let folder = place.root.appendingPathComponent(project + linked)
            let elsewhere = place.root.appendingPathComponent("elsewhere")
            try FileManager.default.moveItem(at: folder, to: elsewhere)
            try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: elsewhere)
            let reader = place.reader()
            _ = reader.read(roots: [place.claude], now: now)
            #expect(counted(reader) == expected)
        }
    }

    /// The totals are written before the list. When the list cannot be, they are taken back: the next pass reads
    /// the same lines again.
    @Test func aListThatCannotBeWrittenTakesTheTotalsBack() throws {
        try with { place in
            try place.write([response("a", 10)], to: "config/projects/p/one.jsonl", modifiedAt: now - 8000)
            let reader = place.reader()
            _ = reader.read(roots: [place.claude], now: now)
            try place.write([response("b", 20)], to: "config/projects/p/two.jsonl", modifiedAt: now - 7000)
            let list = place.store.appendingPathComponent(try #require(place.countedLists().first)).path
            try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: list)
            #expect(reader.read(roots: [place.claude], now: now).failed)
            #expect(counted(reader) == [1, 10])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: list)
            _ = reader.read(roots: [place.claude], now: now)
            #expect(counted(reader) == [2, 30])
        }
    }

    /// The name is the message and its request: one message ID under two requests is two responses.
    @Test func oneMessageUnderTwoRequestsIsTwo() throws {
        try with { place in
            let one = response("a", 10)
            try place.write([one], to: "config/projects/p/one.jsonl", modifiedAt: now - 8000)
            try place.write([one.replacingOccurrences(of: "r-a", with: "r-z")], to: "config/projects/p/two.jsonl",
                            modifiedAt: now - 8000)
            let reader = place.reader()
            _ = reader.read(roots: [place.claude], now: now)
            #expect(counted(reader) == [2, 20])
        }
    }

    /// The part of the cache kept for an hour goes from the log into the day's line; never more than was written.
    @Test func theHourLongCacheReachesTheTotals() throws {
        try with { place in
            func line(_ id: String, _ written: Int, hour: Int) -> String {
                response(id, 1).replacingOccurrences(of: #""output_tokens":0"#, with:
                    #""output_tokens":0,"cache_creation_input_tokens":\#(written),"cache_creation":{"ephemeral_1h_input_tokens":\#(hour)}"#)
            }
            try place.write([line("a", 100, hour: 60), line("b", 10, hour: 500), response("c", 1)],
                            to: "config/projects/p/s.jsonl", modifiedAt: now - 8000)
            let reader = place.reader()
            _ = reader.read(roots: [place.claude], now: now)
            let records = reader.recentRecords(now: now)
            #expect(records.map(\.cachedCreationTokens) == [110] && records.map(\.cachedCreation1hTokens) == [70])
        }
    }

    /// The offsets are gone but the list of counted responses is not: kept, it would call every response
    /// read again "already counted", and the total would stay at nothing.
    @Test func aBrokenCursorFileStillCountsEverythingAgain() throws {
        try with { place in
            try place.write([response("a", 10), response("b", 20)], to: "config/projects/p/s.jsonl", modifiedAt: now - 8000)
            let reader = place.reader()
            _ = reader.read(roots: [place.claude], now: now)
            try Data("{broken".utf8).write(to: place.cursors)
            #expect(reader.read(roots: [place.claude], now: now).failed)
            _ = reader.read(roots: [place.claude], now: now)
            #expect(counted(reader) == [2, 30])
        }
    }

    /// The store as 2.6.x left it: no version, no list, no word on how long a cache is kept, and a copied
    /// response counted twice.
    @Test func claudeIsCountedAgainAfterTheUpdateAndCodexIsNot() throws {
        try with { place in
            let files = ["one", "two", "three"]
            for name in files {
                try place.write([response(name, 10)], to: "config/projects/p/\(name).jsonl", modifiedAt: now - 8000)
            }
            try place.write(turn(500), to: "codex/sessions/2027/01/rollout-1.jsonl", modifiedAt: now - 8000)
            _ = place.reader().read(roots: [place.claude, place.codex], now: now, priorityAccountRefs: ["cli"])

            var cursors = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: place.cursors)) as? [String: Any])
            cursors["version"] = nil
            cursors["firstPassDay"] = "2026-11-01"
            cursors["accounts"] = try #require(cursors["accounts"] as? [String: [String: Any]])
                .mapValues { $0.merging(["completeFromDay": "2026-11-01"]) { $1 } }
            try JSONSerialization.data(withJSONObject: cursors).write(to: place.cursors)
            for name in place.countedLists() { try FileManager.default.removeItem(at: place.store.appendingPathComponent(name)) }
            let log = try #require(try FileManager.default.contentsOfDirectory(atPath: place.store.path)
                .first { $0.hasPrefix("log-usage-") })
            let lines = try String(contentsOf: place.store.appendingPathComponent(log), encoding: .utf8).split(separator: "\n")
            let old = try lines.map { line -> String in
                var record = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
                record["cachedCreation1hTokens"] = nil
                if record["provider"] as? String == "claude" { record["turns"] = 6; record["inputTokens"] = 60 }
                return String(decoding: try JSONSerialization.data(withJSONObject: record), as: UTF8.self)
            }
            try Data((old.joined(separator: "\n") + "\n").utf8).write(to: place.store.appendingPathComponent(log))

            // One response a pass: nothing of Claude's is called complete until the last one is read.
            let reader = place.reader(budget: 300)
            var pass = reader.read(roots: [place.claude, place.codex], now: now, priorityAccountRefs: ["cli"])
            #expect(!pass.pendingAccounts.isEmpty)
            var passes = 1
            while pass.pendingBytes > 0, passes < 20 {
                passes += 1
                pass = reader.read(roots: [place.claude, place.codex], now: now + Double(passes), priorityAccountRefs: ["cli"])
            }
            #expect(counted(reader) == [3, 30])
            #expect(counted(reader, .codex) == [1, 500])
            #expect(pass.firstPassDay == SuggestionRetention.utcDay(now))
            let codex = reader.read(roots: [place.claude, place.codex], now: now + 60, priorityAccountRefs: ["standard"])
            #expect(codex.firstPassDay == "2026-11-01")
        }
    }

    /// A saved account's profile joins only after its first reading: the pass right after launch is made without
    /// it. Its logs were counted the old way all the same, so they too are read again from the start.
    @Test func aProfileThatJoinsAfterTheFirstPassIsCountedAgainToo() throws {
        try with { place in
            let profile = SuggestionLogRoot(provider: .claude, accountRef: "app:work",
                                            directory: place.root.appendingPathComponent("work"))
            try place.write([response("a", 10)], to: "config/projects/p/s.jsonl", modifiedAt: now - 8000)
            try place.write([response("b", 20)], to: "work/projects/p/s.jsonl", modifiedAt: now - 8000)
            try place.write(turn(500), to: "codex/sessions/2027/01/rollout-1.jsonl", modifiedAt: now - 8000)
            _ = place.reader().read(roots: [place.claude, profile, place.codex], now: now)
            try place.makeOld()

            let reader = place.reader()
            _ = reader.read(roots: [place.claude], now: now + 60)
            _ = reader.read(roots: [place.claude, profile, place.codex], now: now + 360)
            #expect(counted(reader) == [2, 30])
            #expect(counted(reader, .codex) == [1, 500])
        }
    }

    /// 2.6.x leaves a response still being written in its cursor file, without the fields added since: that is an
    /// older file, not a broken one, and nothing counted before is dropped for it.
    @Test func anUnfinishedResponseFromBeforeTheUpdateBreaksNothing() throws {
        try with { place in
            try place.write([response("a", 10), response("b", 20, at: -60)], to: "config/projects/p/s.jsonl",
                            modifiedAt: now - 60)
            try place.write(turn(500), to: "codex/sessions/2027/01/rollout-1.jsonl", modifiedAt: now - 8000)
            _ = place.reader().read(roots: [place.claude, place.codex], now: now)
            var state = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: place.cursors)) as? [String: Any])
            state["version"] = nil
            var unfinished = 0
            state["cursors"] = try #require(state["cursors"] as? [String: [String: Any]]).mapValues { cursor in
                guard var pending = cursor["claudePending"] as? [String: Any] else { return cursor }
                unfinished += 1
                pending["cacheCreation1hInputTokens"] = nil
                pending["responseKey"] = nil
                return cursor.merging(["claudePending": pending]) { $1 }
            }
            #expect(unfinished == 1)
            try JSONSerialization.data(withJSONObject: state).write(to: place.cursors)
            for name in place.countedLists() { try FileManager.default.removeItem(at: place.store.appendingPathComponent(name)) }

            let reader = place.reader()
            #expect(!reader.read(roots: [place.claude, place.codex], now: now + 60).failed)
            #expect(counted(reader, .codex) == [1, 500])
        }
    }

    /// The list is taken back with the totals, in memory and on disk: started again, the app would otherwise find
    /// responses called counted that no total has.
    @Test(arguments: [false, true])
    func aFailedCursorSaveForgetsWhatItCounted(restarted: Bool) throws {
        try with { place in
            try place.write([response("a", 10), response("b", 20)], to: "config/projects/p/s.jsonl", modifiedAt: now - 8000)
            let failing = place.reader()
            failing.cursorSaveFault = { throw SwitcherError.io("injected") }
            #expect(failing.read(roots: [place.claude], now: now).failed)
            #expect(counted(failing) == [0, 0])
            failing.cursorSaveFault = nil
            let reader = restarted ? place.reader() : failing
            _ = reader.read(roots: [place.claude], now: now)
            #expect(counted(reader) == [2, 30])
        }
    }

    /// `reset` is for a folder that was emptied: nothing remembered from before it may stand in the way, though
    /// starting over has written a cursor file again.
    @Test func aReaderThatWasResetRemembersNoResponse() throws {
        try with { place in
            try place.write([response("a", 10), response("b", 20)], to: "config/projects/p/s.jsonl", modifiedAt: now - 8000)
            let reader = place.reader()
            _ = reader.read(roots: [place.claude], now: now)
            try SuggestionStateStore(env: place.env, fs: SafeFS(env: place.env)).flush()
            reader.reset()
            try place.reader().startOver(now: now - 10_000)
            _ = reader.read(roots: [place.claude], now: now)
            #expect(counted(reader) == [2, 30])
        }
    }

    @Test func deletedUsageStaysDeleted() throws {
        try with { place in
            let before = [response("a", 10, at: -86_400), response("b", 20, at: -80_000)]
            try place.write(before, to: "config/projects/p/s.jsonl", modifiedAt: now - 80_000)
            let reader = place.reader()
            _ = reader.read(roots: [place.claude], now: now)
            #expect(counted(reader) == [2, 30])
            try SuggestionStateStore(env: place.env, fs: SafeFS(env: place.env)).flush()
            reader.reset()
            try reader.startOver(now: now)

            let next = place.reader()
            let pass = next.read(roots: [place.claude], now: now + 300)
            #expect(counted(next, after: 300) == [0, 0])
            #expect(pass.countedFrom == now)
            // A log not written to since has nothing to count: it is not read from the start for nothing.
            #expect(pass.bytesRead == 0 && pass.pendingBytes == 0)
            try place.write(before + [response("c", 5, at: 400)], to: "config/projects/p/s.jsonl", modifiedAt: now + 500)
            _ = next.read(roots: [place.claude], now: now + 2000)
            #expect(counted(next, after: 2000) == [1, 5])
        }
    }

    /// The clock was a year ahead for a read, and for a deletion before it, and is right again: counting starts at the
    /// first read with the right time, not a year from now, and so does what the totals are complete from.
    @Test(arguments: [true, false])
    func aClockThatWasAheadDoesNotStopTheCounting(deleted: Bool) throws {
        try with { place in
            let ahead = 365 * 86_400.0, before = response("a", 10)
            if deleted { try place.reader().startOver(now: now + ahead) }
            try place.write([before], to: "config/projects/p/s.jsonl", modifiedAt: now - 8000)
            let reader = place.reader()
            _ = reader.read(roots: [place.claude], now: now + ahead + 300, priorityAccountRefs: ["cli"])
            let pass = reader.read(roots: [place.claude], now: now, priorityAccountRefs: ["cli"])
            #expect(counted(reader) == (deleted ? [0, 0] : [1, 10]))
            #expect(pass.firstPassDay == SuggestionRetention.utcDay(now) && pass.countedFrom == (deleted ? now : nil))
            try place.write([before, response("b", 20, at: 100)], to: "config/projects/p/s.jsonl", modifiedAt: now + 200)
            _ = reader.read(roots: [place.claude], now: now + 1000)
            #expect(counted(reader, after: 1000) == (deleted ? [1, 20] : [2, 30]))
            // Three weeks with the app closed are still noticed: a log may have come and gone.
            let later = now + 21 * 86_400
            #expect(reader.read(roots: [place.claude], now: later, priorityAccountRefs: ["cli"]).firstPassDay
                == SuggestionRetention.utcDay(later))
        }
    }

    /// Until a Mac that ran flat has the time again, its clock can be years behind: every log is from the future then,
    /// and nothing the app wrote down is put back to that day.
    @Test func aClockFarBehindIsNotBelieved() throws {
        try with { place in
            try place.write([response("a", 10)], to: "config/projects/p/s.jsonl", modifiedAt: now - 8000)
            let reader = place.reader()
            try reader.startOver(now: now)
            _ = reader.read(roots: [place.claude], now: now + 300, priorityAccountRefs: ["cli"])
            _ = reader.read(roots: [place.claude], now: now - 3000 * 86_400, priorityAccountRefs: ["cli"])
            let pass = reader.read(roots: [place.claude], now: now + 600, priorityAccountRefs: ["cli"])
            #expect(pass.countedFrom == now && pass.firstPassDay == SuggestionRetention.utcDay(now))
        }
    }

    /// What the API tab says of an API key's spend once the learning data was deleted, from the logs to the balance.
    @Test func anAPIKeysSpendStartsOverWithTheDeletion() throws {
        let catalog = try SuggestionCatalog.bundled()
        func price(_ model: SuggestionCatalog.Model) -> Double { model.values.first { $0.code == "inputPricePerMTok" }?.number ?? 0 }
        let model = try #require(catalog.models.first { $0.vendorId == "openai" && price($0) > 0 })
        func turn(_ usd: Double, at seconds: TimeInterval) -> [String] {
            [#"{"type":"turn_context","timestamp":"\#(at(seconds))","payload":{"model":"\#(model.model)","effort":"high"}}"#,
             #"{"type":"event_msg","timestamp":"\#(at(seconds))","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":\#(Int(usd * 1_000_000 / price(model))),"output_tokens":0}}}}"#]
        }
        try with { place in
            let log = "codex/sessions/2027/01/rollout-1.jsonl", yesterday = turn(20, at: -86_400) + turn(20, at: -600)
            try place.write(yesterday, to: log, modifiedAt: now - 600)
            let reader = place.reader()
            func estimate(_ seconds: TimeInterval) throws -> APIUsageEstimate {
                let pass = reader.read(roots: [place.codex], now: now + seconds, priorityAccountRefs: ["standard"])
                let key = APIKeyAccountKey(provider: .codex, accountKey: try #require(reader.accountRefKey(for: "standard")))
                return try #require(APIUsageEstimator.estimate(records: reader.recentRecords(now: now + seconds, days: 35),
                    apiKeyAccounts: [key], catalog: catalog, now: now + seconds, pass: pass)[.openai])
            }
            #expect(try #require(estimate(0).spendLast7DaysUSD).rounded() == 40)
            try SuggestionStateStore(env: place.env, fs: SafeFS(env: place.env)).flush()
            reader.reset()
            try reader.startOver(now: now)
            var shown = try estimate(60)
            #expect(shown.spendIsComplete && shown.spendLast7DaysUSD == nil && shown.dailyRateUSD == nil)
            let balance = APIBudget.balance(amountUSD: 100, asOf: now + 60,
                                            asOfDaySpentUSD: try #require(APIBudgetMath.balanceBaseline(shown, at: now + 60)))
            let old = APIBudget.balance(amountUSD: 100, asOf: now - 60)
            try place.write(yesterday + turn(5, at: 120), to: log, modifiedAt: now + 120)
            shown = try estimate(600)
            #expect(try #require(APIBudgetMath.remaining(balance, estimate: shown, now: now + 600)).rounded() == 95)
            #expect(APIBudgetMath.remaining(old, estimate: shown, now: now + 600) == nil)
        }
    }

    /// While the logs are counted once more after the update, what the person ran comes first: the Guide's line is
    /// about that, and would name a rare model until it is read.
    @Test func aPersonsLogsAreReadBeforeTheAgents() throws {
        try with { place in
            let project = "config/projects/p/"
            try place.write([response("a", 10)], to: project + "one.jsonl", modifiedAt: now - 9000)
            try place.write([response("b", 20, effort: "max")], to: project + "one/subagents/agent-1.jsonl", modifiedAt: now - 8000)
            let reader = place.reader(budget: 300)
            #expect(reader.read(roots: [place.claude], now: now).pendingBytes > 0)
            #expect(counted(reader) == [1, 10])
        }
    }

    /// Codex too: an API key's spend is estimated from its logs.
    @Test func deletedCodexUsageStaysDeleted() throws {
        try with { place in
            try place.write(turn(500), to: "codex/sessions/2027/01/rollout-1.jsonl", modifiedAt: now - 8000)
            let reader = place.reader()
            _ = reader.read(roots: [place.codex], now: now)
            #expect(counted(reader, .codex) == [1, 500])
            try SuggestionStateStore(env: place.env, fs: SafeFS(env: place.env)).flush()
            reader.reset()
            try reader.startOver(now: now)
            let next = place.reader()
            _ = next.read(roots: [place.codex], now: now + 300)
            #expect(counted(next, .codex, after: 300) == [0, 0])
        }
    }

    /// The app's folder went away while it ran, or its totals did in a read with the clock a year ahead: what was
    /// counted went with them, so it is counted again.
    @Test(arguments: [false, true])
    func totalsThatWentAwayAreCountedAgain(clockAhead: Bool) throws {
        try with { place in
            try place.write([response("a", 10), response("b", 20)], to: "config/projects/p/s.jsonl", modifiedAt: now - 8000)
            let reader = place.reader()
            _ = reader.read(roots: [place.claude], now: now)
            if clockAhead { _ = reader.read(roots: [place.claude], now: now + 365 * 86_400) } else {
                try FileManager.default.removeItem(at: place.store)
            }
            #expect(counted(reader) == [0, 0])
            _ = reader.read(roots: [place.claude], now: now + 300)
            #expect(counted(reader) == [2, 30])
        }
    }

    /// 2.7 counted, 2.6.x ran for a while, and 2.7 is back. 2.6.x drops the version and leaves the list alone: Claude's
    /// logs are read from the start, and what the list names is not counted again.
    @Test func goingBackAVersionAndReturningCountsOnce() throws {
        try with { place in
            let path = "config/projects/p/s.jsonl", start = [response("a", 10), response("b", 20)]
            try place.write(start, to: path, modifiedAt: now - 8000)
            _ = place.reader().read(roots: [place.claude], now: now)
            var state = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: place.cursors)) as? [String: Any])
            state["version"] = nil
            try JSONSerialization.data(withJSONObject: state).write(to: place.cursors)
            try place.write(start + [response("c", 40, at: 100)], to: path, modifiedAt: now + 200)
            let reader = place.reader()
            _ = reader.read(roots: [place.claude], now: now + 1000)
            #expect(counted(reader, after: 1000) == [3, 70])
        }
    }

    /// Away for just under the fourteen days a log stays readable: nothing was missed, and a month that began before
    /// is still complete. The time of the last read is what counts, not its day.
    @Test(arguments: [(13.9, "2027-01-01"), (14.5, "2027-01-15")])
    func lessThanFourteenDaysAwayMissesNothing(_ days: Double, _ expected: String) throws {
        try with { place in
            let before = now - days * 86_400
            // Twice that day, five hours apart, with something new each time, and then five hours with nothing new.
            let first = turn(500, at: -days * 86_400 - 36_600), second = turn(500, at: -days * 86_400 - 18_600)
            for (lines, time) in [(first, before - 36_000), (first + second, before - 18_000)] {
                try place.write(lines, to: "codex/sessions/2027/01/rollout-1.jsonl", modifiedAt: time - 60)
                let pass = place.reader().read(roots: [place.codex], now: time, priorityAccountRefs: ["standard"])
                #expect(pass.records.count == 1)
            }
            for minutes in stride(from: 660, through: 18_000, by: 660) {
                _ = place.reader().read(roots: [place.codex], now: before - 18_000 + Double(minutes), priorityAccountRefs: ["standard"])
            }
            let pass = place.reader().read(roots: [place.codex], now: now, priorityAccountRefs: ["standard"])
            #expect(pass.firstPassDay == expected)
        }
    }

    @Test func countedResponsesAreForgottenAfterFortyFiveDays() throws {
        try with { place in
            try place.write([response("a", 10)], to: "config/projects/p/s.jsonl", modifiedAt: now - 8000)
            let reader = place.reader()
            _ = reader.read(roots: [place.claude], now: now)
            #expect(place.countedLists() == ["seen-\(SuggestionRetention.utcDay(now)).jsonl"])
            _ = reader.read(roots: [], now: now + 44 * 86_400)
            #expect(place.countedLists().count == 1)
            _ = reader.read(roots: [], now: now + 45 * 86_400)
            #expect(place.countedLists().isEmpty)
        }
    }

    /// Nothing new in the logs: the cursor file (over a megabyte on a busy Mac) is left as it is. A last line that was
    /// cut short is read again at every pass, and is nothing new either. What a budget has left depends on when the logs
    /// were last read, so with one that is kept to the hour.
    @Test(arguments: ["", #"{"type":"assist"#], [false, true])
    func aQuietPassLeavesTheCursorFileAlone(unfinished: String, budgeted: Bool) throws {
        try with { place in
            let path = "config/projects/p/s.jsonl", reader = place.reader()
            func pass(_ seconds: TimeInterval) throws -> (bytes: Int, file: Int) {
                let bytes = reader.read(roots: [place.claude], now: now + seconds, priorityAccountRefs: budgeted ? ["cli"] : []).bytesRead
                return (bytes, try #require(FileManager.default.attributesOfItem(atPath: place.cursors.path)[.systemFileNumber] as? Int))
            }
            try place.write([response("a", 10)], unfinished: unfinished, to: path, modifiedAt: now - 8000)
            let written = try pass(0).file, quiet = try pass(660)
            #expect(quiet.bytes == unfinished.utf8.count && quiet.file == written)
            let later = try pass(4000).file
            #expect((later == written) == !budgeted)
            try place.write([response("a", 10), response("b", 1)], to: path, modifiedAt: now - 100)
            #expect(try pass(4660).file != later)
        }
    }

    /// Taken away from outside, the file comes back even though what it would say has not changed. Missing, it would
    /// have every log read from the start at every pass, and Codex's added up each time.
    @Test(arguments: [false, true])
    func aCursorFileThatWasTakenAwayIsWrittenAgain(listToo: Bool) throws {
        try with { place in
            try place.write([response("a", 10)], to: "config/projects/p/s.jsonl", modifiedAt: now - 8000)
            let reader = place.reader()
            _ = reader.read(roots: [place.claude], now: now)
            try FileManager.default.removeItem(at: place.cursors)
            if listToo { for name in place.countedLists() { try FileManager.default.removeItem(at: place.store.appendingPathComponent(name)) } }
            _ = reader.read(roots: [place.claude], now: now)
            #expect(FileManager.default.fileExists(atPath: place.cursors.path))
            // The totals are still there, so the response is not counted again.
            #expect(counted(reader) == [1, 10])
        }
    }

    /// Anthropic's list price: a five-minute write is 1.25 times the input price, an hour's is twice.
    @Test func cacheWritesCostMoreThanInput() throws {
        let catalog = try SuggestionCatalog.bundled()
        let account = APIKeyAccountKey(provider: .claude, accountKey: "acct-0123456789abcdef")
        let model = try #require(catalog.models.first { $0.model == "claude-fable-5-2" })
        let price = try #require(model.values.first { $0.code == "inputPricePerMTok" }?.number)
        func timesInput(hour: Int64?) throws -> Double {
            let record = SuggestionLogUsage(day: SuggestionRetention.utcDay(now), provider: .claude,
                accountRef: account.accountKey, model: model.model, effort: "high", turns: 1,
                inputTokens: 1_000_000, cachedInputTokens: 0, cachedCreationTokens: 200_000,
                cachedCreation1hTokens: hour, outputTokens: 0, reasoningTokens: 0, toolVersion: nil)
            let estimate = APIUsageEstimator.estimate(records: [record], apiKeyAccounts: [account],
                                                      catalog: catalog, now: now)
            return try #require(estimate[.anthropic]?.spendLast7DaysUSD) / price
        }
        // Old lines do not say how long the cache was kept; most tools keep it five minutes.
        for (hour, expected) in [(nil, 1.25), (0, 1.25), (200_000, 1.40)] as [(Int64?, Double)] {
            #expect(abs(try timesInput(hour: hour) - expected) < 0.000_001)
        }
    }
}

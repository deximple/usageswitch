import Foundation
import Testing
@testable import SwitcherCore

@Suite("A sign-in that can't be read is not a missing one")
struct KeychainItemTests {
    static let unanswered: [UsageProcessResult.Outcome] = [.timedOut, .exited(1), .exited(36), .exited(51), .exited(128),
                                                           .failedToStart, .stopped]

    @Test("only \"no such item\" and an empty answer are missing")
    func onlyNoSuchItemIsMissing() {
        func item(_ outcome: UsageProcessResult.Outcome, _ lines: [String] = []) -> KeychainItem {
            KeychainItem(UsageProcessResult(lines: lines, outcome: outcome))
        }
        #expect(KeychainItem.notFoundExit == 44)
        #expect(item(.exited(0), ["abc", ""]) == .value("abc"))
        #expect(item(.exited(0)) == .missing && item(.exited(44)) == .missing)
        #expect(item(.outputLimit) == .tooLong && item(.cancelled) == .cancelled)
        for outcome in Self.unanswered { #expect(item(outcome, ["abc"]) == .unreadable, "\(outcome)") }
    }

    private struct Read {
        let state: UsageState?
        let fileReads: Int
        let requests: Int
        let lookup: UsageProcessRequest?
    }

    /// Cursor and Gemini with a good sign-in in their own file and `outcome` from the Keychain.
    private func read(_ provider: UsageProvider, _ outcome: UsageProcessResult.Outcome) -> Read {
        let home = URL(fileURLWithPath: "/tmp/keychain-item")
        let runner = FakeUsageRunner(), http = SpyTransport(), credentials = SpyCredentials(), cursor = FakeUsageHTTP()
        runner.respond = { _ in UsageProcessResult(lines: [], outcome: outcome) }
        credentials.files[home.appendingPathComponent(".cursor/auth.json").path] = Data(#"{"accessToken":"filetoken"}"#.utf8)
        credentials.files[home.appendingPathComponent(".gemini/oauth_creds.json").path] =
            Data(#"{"access_token":"filetoken","expiry_date":9999999999999}"#.utf8)
        let state = provider == .cursor
            ? CursorUsageCollector(enabled: true, runner: runner, http: cursor, home: home, credentials: credentials).collect().first?.state
            : GeminiUsageCollector(enabled: true, http: http, credentials: credentials, runner: runner, home: home).collect().first?.state
        return Read(state: state, fileReads: credentials.reads, requests: http.requests.count + cursor.calls.count,
                    lookup: runner.requests.first)
    }

    /// Ending the lookup leaves macOS's dialog on screen, and an "Always Allow" given after that is not saved.
    @Test("a person has a minute to read macOS's question and type a password", arguments: [UsageProvider.cursor, .gemini])
    func aPersonHasTimeToAnswer(provider: UsageProvider) {
        #expect(read(provider, .timedOut).lookup?.timeout == 60)
    }

    @Test("a Keychain nobody answered for never leads to another file's sign-in", arguments: [UsageProvider.cursor, .gemini])
    func anUnansweredKeychainNeverReadsTheFile(provider: UsageProvider) {
        for outcome in Self.unanswered {
            let read = read(provider, outcome)
            #expect(read.state == .failed(.credentialUnreadable), "\(outcome)")
            #expect(read.fileReads == 0 && read.requests == 0, "\(outcome)")
        }
    }

    @Test("neither does a stopped read, or an answer too long to be a sign-in")
    func aStoppedOrOversizedAnswerNeverReadsTheFile() {
        let want: [(UsageProvider, UsageProcessResult.Outcome, UsageState)] = [
            (.cursor, .cancelled, .unavailable(.noSignIn)), (.cursor, .outputLimit, .unavailable(.noSignIn)),
            (.gemini, .cancelled, .unavailable(.refused)), (.gemini, .outputLimit, .unavailable(.schemaChanged)),
        ]
        for (provider, outcome, state) in want {
            let read = read(provider, outcome)
            #expect(read.state == state && read.fileReads == 0 && read.requests == 0, "\(provider) \(outcome)")
        }
    }

    @Test("a Keychain without the item does", arguments: [UsageProvider.cursor, .gemini])
    func aMissingItemReadsTheFile(provider: UsageProvider) {
        let read = read(provider, .exited(44))
        #expect(read.state == .failed(.network))  // nothing answers here; the request was made
        #expect(read.fileReads == 1 && read.requests == 1)
    }

    @Test("an OpenCode database that is there and can't be read is not the old file's sign-in")
    func anUnreadableDatabaseIsNotTheOldFilesSignIn() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("us-opencode-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let credentials = SpyCredentials(), http = SpyTransport()
        credentials.files[folder.appendingPathComponent("auth.json").path] = Data(#"{"opencode-go":{"type":"api","key":"sk-1"}}"#.utf8)
        let database = folder.appendingPathComponent("opencode.db")
        func makeDatabase(credential columns: String) throws {
            try FileManager.default.removeItem(at: database)
            FileManager.default.createFile(atPath: database.path, contents: nil)
            _ = try SQLiteDB(path: database.path, mode: .readWrite).execute("CREATE TABLE credential (\(columns))")
        }
        func collect() -> UsageState? {
            OpenCodeUsageCollector(enabled: true, http: http, credentials: credentials, home: folder,
                                   environment: ["OPENCODE_DATA_DIR": folder.path]).collect().first?.state
        }
        #expect(collect() == .failed(.network) && http.requests.count == 1)  // no database: the old file's key is used
        try Data(String(repeating: "not a database ", count: 200).utf8).write(to: database)
        #expect(collect() == .failed(.credentialUnreadable) && http.requests.count == 1)
        // It opens, and the page that holds the sign-ins is damaged.
        try makeDatabase(credential: "id, integration_id, value, active, time_created")
        let file = try FileHandle(forWritingTo: database)
        try file.seek(toOffset: 4096)
        try file.write(contentsOf: Data(repeating: 0xFF, count: 4096))
        try file.close()
        #expect(collect() == .failed(.credentialUnreadable) && http.requests.count == 1)
        // It opens, and keeps sign-ins in a way this build doesn't know.
        try makeDatabase(credential: "id, integration, secret")
        #expect(collect() == .unavailable(.schemaChanged) && http.requests.count == 1)
        // OpenCode 1.17.4 made its own table and went on signing in to the file.
        try makeDatabase(credential: "id, connector_id, method_id, label, value, active, time_created, time_updated")
        #expect(collect() == .failed(.network) && http.requests.count == 2)
    }
}

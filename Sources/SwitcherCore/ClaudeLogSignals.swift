import Darwin
import Foundation

/// What status polling needs from Claude's log. The logs are searched whole once per `main.log`;
/// after that only the lines added since the last look are read, however far back the answer lies.
/// Saving and switching read the log directly (`Switcher.activeIdentity`, the recapture guard, launch
/// verification): an answer carried forward is good enough to show, not to name a sign-in with.
final class ClaudeLogSignals: @unchecked Sendable {
    struct Snapshot: Equatable {
        let latestIdentity: ClaudeLog.IdentitySignal?
        /// `main.log` mentions Claude's own multi-account endpoint.
        let nativeMultiAccount: Bool
    }

    /// The answer for one `main.log`, and how far into that file it reaches.
    private struct Progress {
        let inode: ino_t
        /// The file's size at the last look: a file that got shorter was cut and is searched whole again.
        var size: off_t
        /// Just past the last whole line searched. A line still being written is searched again.
        var searched: UInt64
        var fingerprint: String
        var snapshot: Snapshot
        /// A continuation line takes the time of the line it belongs to.
        var lastTimestamp: Date?
    }

    private let log: ClaudeLog
    private let lock = NSLock()
    private var progress: Progress?

    init(log: ClaudeLog) { self.log = log }

    func current() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        var info = stat()
        let exists = stat(log.logsDir.appendingPathComponent("main.log").path, &info) == 0
        let now = exists
            ? "\(info.st_ino):\(info.st_size):\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)" : "missing"
        if let progress, progress.fingerprint == now { return progress.snapshot }
        if exists, var next = progress, next.inode == info.st_ino, next.size <= info.st_size,
           let added = log.readData("main.log", from: next.searched) {
            Self.take(added, into: &next)
            next.fingerprint = now
            next.size = info.st_size
            progress = next
            return next.snapshot
        }
        return searchEverything(exists ? info : nil, fingerprint: now)
    }

    /// The first look, a new file after a rotation, a file that got shorter, no `main.log`, or a look after
    /// a read that failed.
    private func searchEverything(_ main: stat?, fingerprint: String) -> Snapshot {
        // `main.log` is read here before the identity search: whatever is appended in between is then
        // searched twice, never skipped. Folding the same lines in twice gives the same answer.
        let whole = main != nil ? log.readData("main.log", from: 0) : nil
        let identity = log.latestIdentityScan()
        let fresh = Snapshot(latestIdentity: identity.signal,
                             nativeMultiAccount: whole.map(Self.namesMultiAccount) ?? false)
        // "No identity" is kept like any answer once every file was read — a signed-out Claude must not
        // cost a whole-log read on every status poll (audit A-3). After a read that failed it is looked
        // up again next time.
        let complete = identity.complete && (main == nil || whole != nil)
        progress = complete
            ? Progress(inode: main?.st_ino ?? 0, size: main?.st_size ?? 0, searched: whole.map(Self.wholeLines) ?? 0,
                       fingerprint: fingerprint, snapshot: fresh, lastTimestamp: whole.flatMap(Self.lastTimestamp))
            : nil
        return fresh
    }

    /// Newer lines on top of an older answer: the last identity wins, and a logout marker counts until
    /// the next identity.
    private static func take(_ added: Data, into progress: inout Progress) {
        var signal = progress.snapshot.latestIdentity
        let lines = ClaudeLog.parse(String(decoding: added, as: UTF8.self), initialTimestamp: progress.lastTimestamp)
        for line in lines {
            let loggedOut = ClaudeLog.logoutPatterns.contains { line.text.contains($0) }
            if let pair = ClaudeLog.identity(in: line) {
                signal = .init(timestamp: line.timestamp, accountUuid: pair.account, orgUuid: pair.org, loggedOutAfter: loggedOut)
            } else if loggedOut, let last = signal {
                signal = .init(timestamp: last.timestamp, accountUuid: last.accountUuid, orgUuid: last.orgUuid, loggedOutAfter: true)
            }
        }
        progress.lastTimestamp = lines.last?.timestamp ?? progress.lastTimestamp
        progress.snapshot = Snapshot(latestIdentity: signal,
                                     nativeMultiAccount: progress.snapshot.nativeMultiAccount || namesMultiAccount(added))
        progress.searched += wholeLines(added)
    }

    private static func namesMultiAccount(_ data: Data) -> Bool {
        data.range(of: Data(ClaudeLog.multiAccountMarker.utf8)) != nil
    }

    private static func lastTimestamp(_ data: Data) -> Date? {
        ClaudeLog.parse(String(decoding: data.suffix(ClaudeLog.tailBytes), as: UTF8.self)).last?.timestamp
    }

    /// Bytes up to and including the last newline.
    private static func wholeLines(_ data: Data) -> UInt64 {
        data.lastIndex(of: 0x0A).map { UInt64($0 - data.startIndex + 1) } ?? 0
    }
}

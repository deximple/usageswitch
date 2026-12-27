import Foundation

/// When the vendor's server last sent each Claude row its limits: what tells an answer the CLI repeats,
/// because it could not ask, from one just received. A list left out proves nothing alone — a server may
/// send none — so only a row that got one in this run, from the same CLI, is judged. Memory only.
public final class ClaudeServedLimits: @unchecked Sendable {
    /// How long the CLI repeats an earlier reply (one hour), and one read interval. Another `claude` on the
    /// same folder can renew that reply unseen; what is repeated after that is taken for new.
    static let replayLimit: TimeInterval = 3_900
    /// How long an answer without a single limit still counts as "could not ask".
    static let silenceLimit: TimeInterval = 86_400

    private struct Mark { let at: Date; let toolVersion: String?; let login: String? }
    private let lock = NSLock()
    private var marks: [String: Mark] = [:]

    public init() {}

    /// `read`, or a read that got no answer when the CLI only repeated an earlier one. An answer this
    /// build can't read stays what it is: "couldn't connect" would hide that the format changed.
    func settled(_ read: ClaudeUsageCollector.Read, row: String, toolVersion: String?, login: String?,
                 now: Date) -> ClaudeUsageCollector.Read {
        let repeated = isReplay(read.delivery, hasWindows: !read.windows.isEmpty, row: row,
                                toolVersion: toolVersion, login: login, now: now)
        guard repeated, read.state == .ok || read.state == .notReporting else { return read }
        return (.failed(.network), [], read.delivery)
    }

    /// Whether this answer is an earlier one repeated. The CLI repeats a reply only to the account it was
    /// for, so numbers of another `login` are new ones. An answer without any limit needs the same `login`,
    /// or it may be an account that has none.
    func isReplay(_ delivery: ClaudeUsageLimits.Delivery, hasWindows: Bool, row: String,
                  toolVersion: String?, login: String?, now: Date) -> Bool {
        lock.lock(); defer { lock.unlock() }
        switch delivery {
        case .noReport: return false
        case .delivered:
            marks[row] = Mark(at: now, toolVersion: toolVersion, login: login)
            return false
        case .withheld:
            guard let mark = marks[row], mark.toolVersion == toolVersion else { return false }
            let age = now.timeIntervalSince(mark.at)
            guard hasWindows else { return login != nil && login == mark.login && age <= Self.silenceLimit }
            return (login == nil || mark.login == nil || login == mark.login) && age <= Self.replayLimit
        }
    }
}

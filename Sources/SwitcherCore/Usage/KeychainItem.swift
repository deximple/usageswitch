import Foundation

/// What one `security find-generic-password … -w` run says about an item.
enum KeychainItem: Equatable {
    case value(String)
    /// There is no such item, or it is empty. The only answer after which a tool's own file is read instead.
    case missing
    case tooLong, cancelled
    /// Nobody said whether it is there: the permission dialog was denied or not answered in time, or
    /// the Keychain is locked. Another file's sign-in is not an answer to that.
    case unreadable

    /// How long a lookup may take: macOS may be asking whether to allow it, and a person has to read that
    /// and type a password. Ending the lookup leaves the dialog on screen, and an "Always Allow" given
    /// after that is not saved.
    static let timeout: TimeInterval = 60

    /// errSecItemNotFound (-25300) as an exit code: 44.
    static let notFoundExit = Int32(-25300 & 0xFF)

    init(_ result: UsageProcessResult) {
        switch result.outcome {
        case .exited(0):
            let raw = result.lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            self = raw.isEmpty ? .missing : .value(raw)
        case .exited(Self.notFoundExit): self = .missing
        case .outputLimit: self = .tooLong
        case .cancelled: self = .cancelled
        case .exited, .timedOut, .failedToStart, .stopped: self = .unreadable
        }
    }
}

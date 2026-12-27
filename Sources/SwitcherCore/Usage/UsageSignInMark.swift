import CryptoKit
import Foundation

/// SHA-256 of what a read signed in with, so that two reads can be told to be of one sign-in. The same mark
/// is the same sign-in; another proves nothing by itself, since a token is renewed. Memory only.
enum UsageSignInMark {
    static func of(_ provider: UsageProvider, _ parts: String...) -> String {
        SHA256.hash(data: Data(([provider.rawValue] + parts).joined(separator: "\0").utf8))
            .map { String(format: "%02x", $0) }.joined()
    }
}

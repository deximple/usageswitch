import Foundation

/// What an HTTP status says, the same for every tool. 403 is the one each tool means differently; a tool
/// with its own meaning for another one looks at that first (Copilot's 404, Gemini's token exchange).
public enum UsageHTTPStatus: Equatable, Sendable {
    case ok, signInRefused, forbidden, timedOut, rateLimited
    /// Something went wrong on the service's side, or it dropped the request.
    case serverError
    /// Any other answer — a redirect, an address or a method that is gone, a success without a body:
    /// the service is there, and it no longer talks the way this build expects.
    case changed

    public init(_ status: Int) {
        switch status {
        case 200: self = .ok
        case 401: self = .signInRefused
        case 403: self = .forbidden
        case 408: self = .timedOut
        case 429: self = .rateLimited
        case 501: self = .changed  // the service no longer has this method
        case 499, 500...599: self = .serverError
        default: self = .changed
        }
    }

    /// The reading for this status; nil when there is a body to read.
    func state(forbidden: UsageState = .failed(.signInRejected)) -> UsageState? {
        switch self {
        case .ok: nil
        case .signInRefused: .failed(.signInRejected)
        case .forbidden: forbidden
        case .timedOut: .failed(.timeout)
        case .rateLimited: .failed(.rateLimited)
        case .serverError: .failed(.serverError)
        case .changed: .unavailable(.schemaChanged)
        }
    }
}

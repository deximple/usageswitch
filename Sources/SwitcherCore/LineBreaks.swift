import Foundation

/// Where a line of text may wrap. A separator belongs to what comes before it: a wrapped line that
/// starts with "·" or "—" reads as a bullet, or as a new sentence that isn't one.
public enum LineBreaks {
    private static let separators = ["·", "—"]

    /// The same text with the space before every middle dot and em dash made non-breaking, so the
    /// line breaks after the separator and never before it. For text that can wrap.
    public static func bindSeparators(_ text: String) -> String {
        separators.reduce(text) { $0.replacingOccurrences(of: " \($1)", with: "\u{00A0}\($1)") }
    }
}

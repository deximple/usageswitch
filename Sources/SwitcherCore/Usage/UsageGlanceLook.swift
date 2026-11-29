import Foundation

/// The menu list's measures, as plain data the view takes and the tests hold: one grid for every
/// row, so every bar starts at the same 0 and ends at the same 100 down the whole list.
public enum UsageGlanceLook {
    /// The menu's width and its side margin; the list is what is left between the margins.
    public static let menuWidth: Double = 360
    public static let inset: Double = 14
    public static var contentWidth: Double { menuWidth - 2 * inset }

    /// Name · bar · what is left · time to the reset, with one gap between neighbours. The number
    /// column holds a level's mark beside a two-digit number; the reset column holds the longest
    /// time at its boldest.
    public static let nameWidth: Double = 96
    public static let barWidth: Double = 116
    public static let numberWidth: Double = 44
    public static let resetWidth: Double = 52
    public static let gap: Double = 8

    public static let rowHeight: Double = 22
    public static let barHeight: Double = 8
    public static let accountLineHeight: Double = 20

    /// The place before an account's name, where the in-use dot or the attention mark stands.
    public static let markSlot: Double = 12
    public static let dot: Double = 6
    /// The attention mark is wider than the dot: it reaches this far into the margin, which leaves
    /// the same room before the name that the dot has.
    public static let attentionOverhang: Double = 3
    /// How far an account's limit names stand in: a small step past its name, so the name reads
    /// as the heading of the rows under it. The bars do not move — the name column gives the room.
    public static let limitIndent: Double = 18
    /// Between one account's last row and the next account's line: where one account ends.
    public static let accountGap: Double = 6
    public static let providerGap: Double = 18

    public static let nameSize: Double = 12
    public static let numberSize: Double = 12
    public static let resetSize: Double = 11
    public static let accountNameSize: Double = 13
    public static let wordSize: Double = 11
    public static let markerSize: Double = 10
    /// Between the level's mark and the number when both stand in the number column.
    public static let markerGap: Double = 2
    public static let pinSize: Double = 9
}

extension ResetEmphasis.Step {
    /// The weight of the reset time: only the nearest step is bold.
    public var isBold: Bool { self == .nearest }

    /// How strongly the body ink is drawn; nil for `plain`, which is the secondary text colour.
    /// The two faint steps sit below text contrast on purpose — a far reset steps back so a near
    /// one stands out — and come up to readable values when the system asks for more contrast.
    public func inkOpacity(dark: Bool, increasedContrast: Bool) -> Double? {
        switch self {
        case .plain: return nil
        case .nearer, .nearest: return 1
        case .near:
            guard increasedContrast else { return 0.55 }
            return dark ? 0.75 : 0.80
        case .far:
            guard increasedContrast else { return 0.25 }
            return dark ? 0.55 : 0.65
        }
    }
}

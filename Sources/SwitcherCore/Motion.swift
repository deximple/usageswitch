import Foundation

/// When the interface moves, and how. Motion here only ever answers something: the pointer, a
/// section the user opened, a reading that changed while it was on screen. What is seen many
/// times a day — the menu opening, a tab changing, a row appearing — does not animate, and
/// nothing loops. The values are plain data so the rules are checked by tests; views take them
/// through `Motion.animation` and never write a duration of their own.
public enum Motion {
    public enum Role: CaseIterable, Sendable {
        /// The pointer enters or leaves a control: its wash.
        case hover
        /// A control goes down under the pointer.
        case press
        /// One thing takes another's place where it stands, by fading: the refresh glyph and its
        /// spinner, the highlight of the current row.
        case swap
        /// A section opens and what follows makes room: the Guide, a result banner.
        case reveal
        /// The same section closes.
        case dismiss
        /// A reading changed while it was on screen: the bar's length and level. The number beside
        /// it changes at once.
        case value
    }

    /// A cubic Bézier timing curve, by its two control points.
    public struct Curve: Equatable, Sendable {
        public let x1: Double
        public let y1: Double
        public let x2: Double
        public let y2: Double

        /// Out at full speed, settling at the end. The one curve everything uses: what moves has
        /// already happened — a click, a new reading — and the screen should be seen to follow at once.
        public static let easeOut = Curve(x1: 0.23, y1: 1, x2: 0.32, y2: 1)

        /// Whether the curve leaves its start at least as fast as it would at a constant speed.
        public var startsFast: Bool { y1 >= x1 }
    }

    public struct Timing: Equatable, Sendable {
        /// Seconds.
        public let duration: Double
        public let curve: Curve
    }

    /// How a role moves; nil where the change is immediate. Reduce Motion keeps what only fades
    /// or changes color and drops whatever travels, resizes or scales.
    public static func timing(_ role: Role, reduceMotion: Bool) -> Timing? {
        if reduceMotion && moves(role) { return nil }
        switch role {
        case .hover: return Timing(duration: 0.12, curve: .easeOut)
        case .press: return Timing(duration: 0.08, curve: .easeOut)
        case .swap: return Timing(duration: 0.15, curve: .easeOut)
        case .reveal: return Timing(duration: 0.25, curve: .easeOut)
        case .dismiss: return Timing(duration: 0.15, curve: .easeOut)
        case .value: return Timing(duration: 0.3, curve: .easeOut)
        }
    }

    /// Whether the role travels, resizes or scales something rather than only fading or recoloring it.
    public static func moves(_ role: Role) -> Bool {
        switch role {
        case .hover, .swap: false
        case .press, .reveal, .dismiss, .value: true
        }
    }

    /// How far a control shrinks while it is held down.
    public static func pressScale(reduceMotion: Bool) -> Double { reduceMotion ? 1 : 0.97 }

    /// The `--motion-scale` launch option: every animation takes this many times as long, so its
    /// frames can be looked at. Anything that isn't a positive number leaves the speed alone.
    public static func inspectionScale(_ argument: String?) -> Double {
        guard let argument, let scale = Double(argument), scale.isFinite, scale > 0 else { return 1 }
        return scale
    }
}

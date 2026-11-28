import SwiftUI
import SwitcherCore

extension Motion {
    /// The SwiftUI animation for a role; nil where the change is immediate. Every animation in
    /// the app comes from here, so `--motion-scale` slows all of them together.
    static func animation(_ role: Role, reduceMotion: Bool) -> Animation? {
        guard let timing = timing(role, reduceMotion: reduceMotion) else { return nil }
        let curve = timing.curve
        return Animation.timingCurve(curve.x1, curve.y1, curve.x2, curve.y2, duration: timing.duration)
            .speed(1 / LaunchOptions.motionScale)
    }
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    let role: Motion.Role
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(Motion.animation(role, reduceMotion: reduceMotion), value: value)
    }
}

/// A section that opens is uncovered from its top edge down, exactly as far as what follows has
/// moved out of its way, and covered again the same way when it closes. Nothing slides over
/// anything else: the section and its neighbor never share a point of the screen. With Reduce
/// Motion there is no animation to run it, so the section only appears and disappears.
private struct RevealModifier: ViewModifier {
    /// 0 covered … 1 open.
    let open: Double

    func body(content: Content) -> some View {
        // Never a scale of exactly zero: that is a transform with no inverse.
        content
            .mask(alignment: .top) { Rectangle().scaleEffect(x: 1, y: max(open, 0.001), anchor: .top) }
            .opacity(open)
    }
}

extension AnyTransition {
    /// How a section comes and goes while its neighbors make room (`Motion.Role.reveal` and
    /// `.dismiss`): the same path in both directions.
    static var reveal: AnyTransition {
        .modifier(active: RevealModifier(open: 0), identity: RevealModifier(open: 1))
    }
}

extension View {
    /// Animates the changes of this view that come with `value`, the way `role` moves.
    func motion<Value: Equatable>(_ role: Motion.Role, value: Value) -> some View {
        modifier(MotionModifier(role: role, value: value))
    }
}

extension Text {
    /// Text that may wrap: no line of it starts with a separator (`LineBreaks`).
    init(wrapping text: String) {
        self.init(LineBreaks.bindSeparators(text))
    }
}

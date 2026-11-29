import AppKit
import SwiftUI
import SwitcherCore

/// Where the things a guide step can light are on screen: each row and account line of the list
/// and the tabs report their bounds, and the guide's overlay reads them.
struct GuideSpotKey: PreferenceKey {
    static var defaultValue: [ReadingGuide.Spot: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [ReadingGuide.Spot: Anchor<CGRect>],
                       nextValue: () -> [ReadingGuide.Spot: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    /// Says where this view is, so a step of the reading guide can light it. In the guide's own
    /// example list it is also somewhere the list can be moved to (`ReadingGuide.scrollTarget`).
    func guideSpot(_ spot: ReadingGuide.Spot, scrollTarget: Bool = false) -> some View {
        modifier(GuideScrollTarget(spot: scrollTarget ? spot : nil))
            .anchorPreference(key: GuideSpotKey.self, value: .bounds) { [spot: $0] }
    }
}

/// The spot as an identity the scroll view can find. Only in the example list: the user's own
/// rows keep the identity the list gave them.
private struct GuideScrollTarget: ViewModifier {
    let spot: ReadingGuide.Spot?

    func body(content: Content) -> some View {
        if let spot { content.id(spot) } else { content }
    }
}

/// The reading guide over the menu: everything is dimmed but what the step lights, and a bubble
/// beside it says what it is. What a step lights and says is decided in Core (`ReadingGuide`);
/// where the bubble stands, too (`ReadingGuideLook.place`).
struct ReadingGuideOverlay: View {
    let step: ReadingGuide.Step
    /// The frames of what the step lights, in this overlay's own coordinates.
    let spots: [CGRect]
    /// The user's warning line: the colour step shows its levels by it.
    let warnAt: Double
    let onNext: () -> Void
    let onBack: () -> Void
    let onSkip: () -> Void

    /// Each step's bubble as it was last measured: where a bubble stands depends on its own height.
    @State private var bubbleHeights: [ReadingGuide.Step: CGFloat] = [:]
    @Environment(\.colorScheme) private var scheme

    private typealias Look = ReadingGuideLook

    var body: some View {
        GeometryReader { proxy in
            let lit = Look.litFrame(around: spots)
            ZStack(alignment: .topLeading) {
                // The lit frame moves to the next place; with Reduce Motion it is simply there.
                Spotlight(hole: lit ?? .zero, radius: Look.spotRadius)
                    .fill(Color.black.opacity(Look.dim(dark: scheme == .dark)), style: FillStyle(eoFill: true))
                    .motion(.value, value: step)
                    // Nothing under the guide is clickable while it is open, the lit part included.
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
                let step = step
                let height = bubbleHeights[step] ?? 130
                let placed = lit.map {
                    Look.place(spot: $0.insetBy(dx: Look.spotReach, dy: Look.spotReach),
                               bubbleHeight: height, in: proxy.size)
                }
                // With nothing to light the bubble still stands: the way on and the way out are in it.
                let frame = placed?.bubble ?? Look.placeAlone(bubbleHeight: height, in: proxy.size)
                // One bubble a step: the last one fades where it stood, this one appears where
                // it belongs. They never share a layout, so nothing jumps while they swap.
                ZStack(alignment: .topLeading) {
                    if let placed {
                        Notch(pointsUp: placed.below)
                            .fill(Theme.canvas)
                            .frame(width: 2 * Look.notch, height: Look.notch)
                            .offset(x: placed.notchX - Look.notch,
                                    y: placed.below ? frame.minY - Look.notch : frame.maxY)
                            .accessibilityHidden(true)
                    }
                    bubble
                        .frame(width: Look.bubbleWidth)
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { bubbleHeights[step] = $0 }
                        .offset(x: frame.minX, y: frame.minY)
                }
                .id(step)
                .transition(.opacity)
            }
            .motion(.swap, value: step)
        }
        .background {
            GuideKeys { move in
                switch move {
                case .next: onNext()
                case .back: onBack()
                case .skip: onSkip()
                }
            }
            .accessibilityHidden(true)
        }
        .onChange(of: step, initial: true) { _, step in
            AccessibilityNotification.Announcement(
                ([ReadingGuide.spokenTitle(for: step)] + ReadingGuide.text(for: step)).joined(separator: " ")).post()
        }
    }

    // MARK: - The bubble

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                let paragraphs = ReadingGuide.text(for: step)
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { index, paragraph in
                    // The first sentence is the step; what follows it is an aside.
                    Text(wrapping: paragraph)
                        .font(.system(size: index == 0 ? Look.textSize : 11))
                        .foregroundStyle(index == 0 ? Theme.ink : Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                switch step {
                case .color: levels
                case .resetTime: resetScale
                case .row, .accountLine, .tabs: EmptyView()
                }
            }
            controls
        }
        .padding(Look.bubblePadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The menu's own ground, undimmed: the bubble is as bright as what it points at.
        .background(RoundedRectangle(cornerRadius: Look.bubbleRadius).fill(Theme.canvas))
        .overlay(RoundedRectangle(cornerRadius: Look.bubbleRadius).strokeBorder(Theme.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(ReadingGuide.spokenTitle(for: step)))
    }

    /// "2 / 5", then the way out and the way on. The last step has one button: there is nothing
    /// left to skip.
    private var controls: some View {
        HStack(spacing: 12) {
            Text(verbatim: "\(step.number) / \(ReadingGuide.Step.allCases.count)")
                .font(Theme.small.monospacedDigit()).foregroundStyle(Theme.inkMuted)
                .accessibilityHidden(true)
            Spacer(minLength: 8)
            if step.isLast {
                Button(L10n.t(.guideDone), action: onNext)
                    .buttonStyle(ActionButtonStyle(small: true))
            } else {
                Button(L10n.t(.guideSkip), action: onSkip)
                    .buttonStyle(.plain)
                    .font(Theme.caption).foregroundStyle(Theme.inkMuted)
                Button(L10n.t(.guideNext), action: onNext)
                    .buttonStyle(ActionButtonStyle(small: true))
            }
        }
    }

    /// The colour step's legend: the levels as the list itself draws them, by the user's warning line.
    private var levels: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(ReadingGuide.levels(warnAt: warnAt), id: \.role) { level in
                HStack(spacing: UsageGlanceLook.gap) {
                    UsageBar(left: level.left, role: level.role, height: UsageGlanceLook.barHeight)
                        .frame(width: 96)
                    UsageGlanceNumber(left: level.left, role: level.role,
                                      marker: level.role == .ample ? nil : .level(level.role))
                        .frame(width: UsageGlanceLook.numberWidth)
                    Text(level.caption).font(Theme.small).foregroundStyle(Theme.inkMuted)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(height: 18)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(level.left)%, \(level.caption)"))
            }
        }
    }

    /// The reset step's scale: one time at each strength, far to near.
    private var resetScale: some View {
        HStack(spacing: 0) {
            Text(L10n.t(.guideFar)).font(Theme.small).foregroundStyle(Theme.inkMuted)
            ForEach(ReadingGuide.resetScale(), id: \.text) { example in
                Spacer(minLength: 6)
                UsageGlanceResetTime(text: example.text, step: example.step)
            }
            Spacer(minLength: 6)
            Text(L10n.t(.guideNear)).font(Theme.small).foregroundStyle(Theme.inkMuted)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The guide's keys: which key does what is Core's rule (`ReadingGuide.answer`). They are taken
/// from the window the guide is in and from no other — the guide can be left open in the menu
/// while the main window is typed in. A key monitor rather than invisible buttons with
/// shortcuts, which would stand in the accessibility tree as buttons with no name.
private struct GuideKeys: NSViewRepresentable {
    let onMove: (ReadingGuide.Move) -> Void

    func makeNSView(context: Context) -> Catcher { Catcher() }

    func updateNSView(_ view: Catcher, context: Context) { view.onMove = onMove }

    static func dismantleNSView(_ view: Catcher, coordinator: ()) { view.stop() }

    final class Catcher: NSView {
        var onMove: ((ReadingGuide.Move) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === self.window else { return event }
                let commandKeys = !event.modifierFlags.intersection([.command, .control, .option]).isEmpty
                switch ReadingGuide.answer(toKeyCode: event.keyCode, withCommandKeys: commandKeys,
                                           isRepeat: event.isARepeat) {
                case .pass: return event
                case .taken: return nil
                case .move(let move):
                    self.onMove?(move)
                    return nil
                }
            }
        }

        func stop() {
            monitor.map(NSEvent.removeMonitor)
            monitor = nil
        }
    }
}

/// The dimmed cover with the lit frame cut out of it. The frame is the shape's own animatable
/// data, so it moves from one step's place to the next.
private struct Spotlight: Shape {
    var hole: CGRect
    let radius: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(AnimatablePair(hole.minX, hole.minY), AnimatablePair(hole.width, hole.height)) }
        set {
            hole = CGRect(x: newValue.first.first, y: newValue.first.second,
                          width: newValue.second.first, height: newValue.second.second)
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        if !hole.isEmpty {
            path.addRoundedRect(in: hole, cornerSize: CGSize(width: radius, height: radius))
        }
        return path
    }
}

/// The small point on the bubble's edge, toward what the bubble explains.
private struct Notch: Shape {
    let pointsUp: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if pointsUp {
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        } else {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        }
        path.closeSubpath()
        return path
    }
}

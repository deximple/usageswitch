import SwiftUI
import SwitcherCore

/// Design tokens. Direction: system language — semantic colors and SF Pro throughout so light and
/// dark come from the OS instead of a hand-tuned pair; SF Mono for identifiers.
enum Theme {
    // Surfaces
    static let canvas = Color(nsColor: .windowBackgroundColor)
    static let surface = Color(nsColor: .controlBackgroundColor)
    static let surfaceRaised = Color(nsColor: .textBackgroundColor)
    static let hairline = Color(nsColor: .separatorColor)
    static let ink = Color(nsColor: .labelColor)
    static let inkMuted = Color(nsColor: .secondaryLabelColor)

    // Semantic state colors
    static let active = Color(nsColor: .controlAccentColor)
    /// What marks the current account or a pending suggestion: the accent color, moved only as far as
    /// it needs to reach 3:1 where it sits (`StatusPalette.currentMarker`).
    static let current = fromAccent { StatusPalette.currentMarker($0, dark: $1) }
    /// The dot on a confirmed environment's badge (system blue, deepened in light to reach 3:1).
    static let environmentActive = adaptive(StatusPalette.environmentMarker)
    static let ready = adaptive(StatusPalette.ready)
    static let relogin = Color(nsColor: .systemOrange)
    static let alias = Color(nsColor: .secondaryLabelColor)
    static let danger = Color(nsColor: .systemRed)

    // Usage bars. The fill follows how much is left (ample, warning, critical), a used-up bar is
    // empty and a stale reading is grey. The hex values live in SwitcherCore's `UsageBarPalette`,
    // where tests hold the dark fills, the light borders and the markers to 3:1 against the canvas
    // and the track, and keep neighboring levels apart for every kind of color vision.
    static let usageTrack = adaptive(UsageBarPalette.track)
    /// The warning glyph: a low limit, an early run-out, a Guide note that needs a look.
    static let usageWarn = adaptive(UsageBarPalette.warning.marker)
    /// The critical and used-up glyphs, and a failure note's.
    static let usageCritical = adaptive(UsageBarPalette.critical.marker)
    static let usageStale = Color(nsColor: .tertiaryLabelColor)
    private struct UsageLook {
        let fill: Color
        let rim: Color
        let marker: Color
    }
    private static let usageLooks: [UsageBarPalette.Role: UsageLook] = Dictionary(
        uniqueKeysWithValues: UsageBarPalette.Role.allCases.compactMap { role -> (UsageBarPalette.Role, UsageLook)? in
            guard let look = UsageBarPalette.look(for: role) else { return nil }
            return (role, UsageLook(fill: adaptive(look.fill), rim: Color(nsColor: nsColor(look.rim)),
                                    marker: adaptive(look.marker)))
        })

    static func usageFill(_ role: UsageBarPalette.Role) -> Color { usageLooks[role]?.fill ?? usageStale }
    /// The 1pt border a fill carries in light, where the border and not the fill reaches 3:1.
    static func usageRim(_ role: UsageBarPalette.Role) -> Color? { usageLooks[role]?.rim }
    /// The glyph beside the number: the border's tone in light, the fill in dark.
    static func usageMarker(_ role: UsageBarPalette.Role) -> Color { usageLooks[role]?.marker ?? inkMuted }

    // State chips. The text is always `ink`; the marker beside it carries the color. The hex pairs
    // live in SwitcherCore's `StatusPalette`, where tests hold each marker to 3:1 on the well.
    static let chipWell = adaptive(StatusPalette.chipWell)

    /// The current marker follows the user's accent color; the others are fixed.
    static func marker(_ marker: StatusMarker) -> Color {
        StatusPalette.tint(for: marker).map(adaptive) ?? current
    }

    // Quiet buttons: the label is the button's own color on a faint wash of it, held to 4.5:1 there.
    /// For a button with no color of its own (Details, Hide, Cancel, Sign in again).
    static let quietMuted = adaptive(StatusPalette.quietMuted)
    /// For a quiet action in the accent color (Connect usage, Add Codex account).
    static let quietAccent = fromAccent { StatusPalette.quietLabel($0, dark: $1) }

    // The primary button. Its fill is the user's accent color with the brightness moved until the
    // label reads on it at 4.5:1 (`StatusPalette.accentFill`); the hue stays theirs.
    static let onFill = adaptive(StatusPalette.labelOnFill)
    static let accentFill = fromAccent { StatusPalette.accentFill($0, dark: $1) }

    /// A color made from the user's accent color as it is drawn in the view's appearance. The
    /// transform searches up to 100 steps, so each accent and appearance is worked out once.
    private static func fromAccent(_ transform: @escaping @Sendable (UInt32, Bool) -> UInt32) -> Color {
        let cache = AccentCache()
        return Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            var accent: NSColor?
            appearance.performAsCurrentDrawingAppearance {
                accent = NSColor.controlAccentColor.usingColorSpace(.sRGB)
            }
            guard let accent else { return .controlAccentColor }
            let channels = [accent.redComponent, accent.greenComponent, accent.blueComponent]
            let hex = channels.reduce(UInt32(0)) { $0 << 8 | UInt32((min(max($1, 0), 1) * 255).rounded()) }
            return nsColor(cache.value(for: hex, dark: dark, transform))
        })
    }

    /// Results of one accent transform, by accent and appearance.
    private final class AccentCache: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [UInt64: UInt32] = [:]

        func value(for accent: UInt32, dark: Bool, _ transform: (UInt32, Bool) -> UInt32) -> UInt32 {
            let key = UInt64(accent) << 1 | (dark ? 1 : 0)
            if let known = lock.withLock({ values[key] }) { return known }
            let computed = transform(accent, dark)
            lock.withLock { values[key] = computed }
            return computed
        }
    }

    /// A color that follows the view's light/dark appearance, from an sRGB hex pair.
    fileprivate static func adaptive(_ tint: UsageBarTint) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return nsColor(dark ? tint.dark : tint.light)
        })
    }

    private static func nsColor(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    // Typography
    static let display = Font.system(size: 22, weight: .semibold)
    static let title = Font.system(size: 14, weight: .semibold)
    static let rowTitle = Font.system(size: 14, weight: .semibold)
    static let eyebrow = Font.system(size: 11, weight: .medium)
    static let body = Font.system(size: 13)
    static let caption = Font.system(size: 11.5)
    /// The smallest text size: metadata, badges, secondary actions. Nothing goes below it.
    static let small = Font.system(size: 11)
    static let mono = Font.system(size: 11, design: .monospaced)

    // Rhythm (deliberately uneven: tight inside rows, generous between groups)
    static let gapTight: CGFloat = 4
    static let gapRow: CGFloat = 12
    static let gapGroup: CGFloat = 24
    static let radiusCard: CGFloat = 14
    static let radiusChip: CGFloat = 6
    /// A provider's icon in the usage list, and the gap between it and the provider's name.
    static let providerIcon: CGFloat = 18
    static let providerIconGap: CGFloat = 8
    /// One step in: what belongs to a provider starts where the provider's name starts, so the
    /// icon hangs alone in front of its group. The one nesting step the list has.
    static let nestStep = providerIcon + providerIconGap
    /// A small step under an account's name: its email, limits and notes start this far in.
    static let accountStep: CGFloat = 6
    /// Account rows (Claude and Codex tabs). A row's text stands on the column's edge, where the
    /// text of every other tab stands; the wash that marks the current row reaches this far past
    /// it into the margin, the way a list selection does.
    static func rowInset(compact: Bool) -> CGFloat { compact ? 10 : 14 }
}

/// The second line of an account row in the Claude and Codex tabs: the email and the word the row
/// says about its state — the line the usage list has. Where the two do not fit side by side (the
/// menu, with a long word), the word takes the line below instead of cutting the address.
struct AccountEmailLine<Email: View, Word: View>: View {
    private let email: Email
    private let word: Word

    init(@ViewBuilder email: () -> Email, @ViewBuilder word: () -> Word) {
        self.email = email()
        self.word = word()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { email; word }
            VStack(alignment: .leading, spacing: Theme.gapTight) { email; word }
        }
        // The chosen arrangement moves with its row when a notice makes room above the list.
        .geometryGroup()
    }
}

/// A state label that never rides on color alone: the marker carries the color and a glyph of
/// its own, the text stays at full reading contrast.
struct Chip: View {
    let text: String
    var marker: StatusMarker? = nil
    /// The marker's color where it is not the marker's own: the usage list marks "in use" in the
    /// system blue of a confirmed sign-in, whatever the user's accent color is.
    var markerTint: Color? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let marker {
                Image(systemName: marker.symbol).foregroundStyle(markerTint ?? Theme.marker(marker))
                    .accessibilityHidden(true)
            }
            Text(text).foregroundStyle(Theme.ink)
                .accessibilityLabel(text)
        }
        .font(.system(size: 11, weight: .medium))
        .lineLimit(1)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                .fill(Theme.chipWell))
    }
}

/// Primary action button with designed hover/press/focus states. `small` is the quiet
/// in-row size (Details): same states, 11pt, the control radius. Its shape, size and background
/// come from `ActionButtonLook`, which also decides where a secondary button is glass.
struct ActionButtonStyle: ButtonStyle {
    var tint: Color = Theme.accentFill
    /// The text on a filled button.
    var label: Color = Theme.onFill
    var prominent = true
    var small = false

    func makeBody(configuration: Configuration) -> some View {
        StyledButton(configuration: configuration, tint: tint, label: label, prominent: prominent, small: small)
    }

    private struct StyledButton: View {
        let configuration: Configuration
        let tint: Color
        let label: Color
        let prominent: Bool
        let small: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.glassChrome) private var chrome

        var body: some View {
            let look = ActionButtonLook(prominent: prominent, small: small, chrome: chrome)
            if let radius = look.cornerRadius {
                styled(look, RoundedRectangle(cornerRadius: radius, style: .continuous))
            } else {
                styled(look, Capsule(style: .continuous))
            }
        }

        private func styled(_ look: ActionButtonLook, _ shape: some InsettableShape) -> some View {
            configuration.label
                .font(.system(size: look.fontSize, weight: look.semibold ? .semibold : .medium))
                .padding(.horizontal, look.horizontalPadding)
                .padding(.vertical, look.verticalPadding)
                .foregroundStyle(labelColor(look.label))
                .background(shape.fill(tint.opacity(
                    look.background.opacity(hovering: hovering, pressed: configuration.isPressed))))
                .background(shape.fill(look.background == .plate ? Theme.canvas : .clear))
                .modifier(GlassBackdrop(shape: shape, enabled: look.background == .glass))
                .overlay(shape.strokeBorder(focused ? tint : .clear, lineWidth: 2).padding(-3))
                .scaleEffect(configuration.isPressed ? Motion.pressScale(reduceMotion: reduceMotion) : 1)
                .opacity(enabled ? 1 : 0.4)
                .animation(Motion.animation(.hover, reduceMotion: reduceMotion), value: hovering)
                .animation(Motion.animation(.press, reduceMotion: reduceMotion), value: configuration.isPressed)
                .onHover { hovering = $0 }
        }

        private func labelColor(_ kind: ActionButtonLook.Label) -> Color {
            switch kind {
            case .onFill: label
            case .tint: tint
            case .ink: Theme.ink
            }
        }
    }
}

/// A glyph-only button (info, rename, refresh). The glyph stands alone at rest; under the pointer
/// it gets a wash, and what answers a click reaches past the glyph (`IconButtonLook`). The reach
/// is taken back from the layout, so the button's neighbors stay where they are.
struct IconButtonStyle: ButtonStyle {
    /// False where the button is disabled only while it shows its own progress.
    var dimsWhenDisabled = true

    func makeBody(configuration: Configuration) -> some View {
        StyledIcon(configuration: configuration, dimsWhenDisabled: dimsWhenDisabled)
    }

    private struct StyledIcon: View {
        let configuration: Configuration
        let dimsWhenDisabled: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            let wash = IconButtonLook.washOpacity(hovering: hovering && enabled,
                                                  pressed: configuration.isPressed)
            configuration.label
                .padding(IconButtonLook.reach)
                .background(shape.fill(Theme.quietMuted.opacity(wash)))
                // The keyboard's focus is drawn on the click target, as the text buttons draw theirs.
                .overlay(shape.strokeBorder(focused ? Theme.quietMuted : .clear, lineWidth: 2))
                .contentShape(shape)
                .padding(-IconButtonLook.reach)
                .opacity(enabled || !dimsWhenDisabled ? 1 : 0.4)
                .animation(Motion.animation(.hover, reduceMotion: reduceMotion), value: hovering)
                .animation(Motion.animation(.press, reduceMotion: reduceMotion), value: configuration.isPressed)
                .onHover { hovering = $0 }
        }
    }
}

extension ActionButtonStyle {
    /// A filled button in a fixed fill and label: `StatusPalette` holds each pair to 4.5:1.
    init(filled pair: StatusPalette.FilledButton) {
        self.init(tint: Theme.adaptive(pair.fill), label: Theme.adaptive(pair.label))
    }
}

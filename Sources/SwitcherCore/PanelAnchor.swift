import CoreGraphics
import Foundation

/// The menu-bar panel hangs from the menu bar: its top edge is where it belongs, and its height
/// is whatever its content needs. The system's panel does not follow its content down — after
/// a tall tab it stays as tall, and a shorter tab is drawn in the middle of it, in the air below
/// the bar. This is the correction, as a value: the frame the panel should have.
public enum PanelAnchor {
    /// Frames are whole points; anything smaller than this is rounding, not a change.
    static let slack: CGFloat = 0.5

    /// The panel's frame (AppKit's: origin bottom-left, y upwards) with the height its content
    /// needs, hanging from the top edge it has. Nil when it already has that height, and when no
    /// height has been measured yet. The height is the content's rounded up to a whole point —
    /// a window is whole points tall on an ordinary display, and the content is never cut off.
    public static func frame(_ current: CGRect, fitting content: CGFloat) -> CGRect? {
        let height = content.rounded(.up)
        guard content > 0, abs(current.height - height) >= slack else { return nil }
        return CGRect(x: current.minX, y: current.maxY - height, width: current.width, height: height)
    }
}

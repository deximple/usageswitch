import Foundation

/// How macOS lays out an app icon. The icon is a tile inside a larger, clear canvas: the tile is 824
/// of the canvas's 1024 points. An icon drawn at a slot's size therefore shows a tile about a fifth
/// smaller than the slot, set in from its edges, so it lines up with nothing beside it.
public enum AppIconGrid {
    /// The tile's width as a share of the icon's canvas.
    public static let tileShare = 824.0 / 1024.0

    /// The size to draw an app icon at so that its tile, not its canvas, is `slot` points wide. The
    /// clear margin then falls outside the slot.
    public static func drawSize(fillingSlot slot: Double) -> Double {
        slot / tileShare
    }
}

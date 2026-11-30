import CoreGraphics
import Foundation
import Testing
@testable import SwitcherCore

/// The menu-bar panel hangs from the menu bar, as tall as its content. Measured on the real
/// panel (owner's report, 2026-11-30): after the Usage tab the window stayed 604 points tall,
/// and the shorter Claude tab was drawn in its middle — its tabs 165 points below the window's
/// top instead of 14. The rule gives the window the content's height and keeps its top.
@Suite("The menu panel hangs from its top edge, as tall as its content")
struct PanelAnchorTests {
    /// AppKit's frame: the origin is the bottom-left corner and y grows upwards, so the top is maxY.
    private func frame(bottom: Double, height: Double) -> CGRect {
        CGRect(x: 1926, y: bottom, width: 360, height: height)
    }

    /// The Usage tab's panel as it was measured: 604 tall, its top 32 below a 2160-point screen's.
    private var usage: CGRect { frame(bottom: 1524, height: 604) }

    /// A shorter tab: the window gets shorter from the bottom, and its top stays where it is.
    @Test func aShorterTabShortensThePanelFromTheBottom() throws {
        let claude = try #require(PanelAnchor.frame(usage, fitting: 303))
        #expect(claude == frame(bottom: 1825, height: 303))
        #expect(claude.maxY == usage.maxY)
        #expect(claude.minX == usage.minX && claude.width == usage.width)
    }

    /// A taller tab grows downwards, not up over the menu bar.
    @Test func aTallerTabGrowsDownwards() throws {
        let claude = frame(bottom: 1825, height: 303)
        let back = try #require(PanelAnchor.frame(claude, fitting: 604))
        #expect(back == usage)
        #expect(try #require(PanelAnchor.frame(claude, fitting: 379)).maxY == claude.maxY)
    }

    /// A panel that already has the height is left alone.
    @Test func aPanelOfTheRightHeightIsLeftAlone() {
        #expect(PanelAnchor.frame(usage, fitting: 604) == nil)
    }

    /// A window is whole points tall on an ordinary display, and content can be a fraction
    /// taller than a whole number: the window gets the next whole point, so nothing is cut off —
    /// and once it has it, it is not given it again every time the panel redraws.
    @Test func aFractionOfAPointRoundsUpOnceAndSettles() throws {
        #expect(PanelAnchor.frame(usage, fitting: 603.6) == nil)
        let taller = try #require(PanelAnchor.frame(usage, fitting: 604.3))
        #expect(taller == frame(bottom: 1523, height: 605))
        #expect(PanelAnchor.frame(taller, fitting: 604.3) == nil)
        let claude = try #require(PanelAnchor.frame(usage, fitting: 303.5))
        #expect(claude.height == 304)
        #expect(PanelAnchor.frame(claude, fitting: 303.5) == nil)
    }

    /// Nothing measured yet is not a height to give a window.
    @Test func noHeightIsNoFrame() {
        #expect(PanelAnchor.frame(usage, fitting: 0) == nil)
        #expect(PanelAnchor.frame(usage, fitting: -12) == nil)
    }

    // MARK: - On screen

    private func source(_ name: String) throws -> String {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ClaudeSwitcher")
        return try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    }

    /// The menu-bar panel, and only it, hangs this way: the content's own height is measured,
    /// the window is given it by Core's rule alone, and the content stands at the window's top.
    @Test func theMenuBarPanelHangsFromTheMenuBar() throws {
        let app = try source("App.swift")
        #expect(app.contains("MenuView(model: model, codex: codex, usage: usage, tabs: tabs)\n                    .modifier(HangsFromTheMenuBar())"))
        #expect(app.components(separatedBy: "HangsFromTheMenuBar()").count == 2)
        let fit = try source("MenuBarPanelFit.swift")
        #expect(fit.contains(".onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height = $0 }"))
        #expect(fit.contains(".frame(maxHeight: .infinity, alignment: .top)"))
        #expect(fit.contains("PanelAnchor.frame(window.frame, fitting: wanted)"))
        #expect(fit.components(separatedBy: "setFrame(").count == 2)
        // Opened again, the panel is fitted again: whatever size the system shows it at.
        #expect(fit.contains("#selector(fitAgain), name: NSWindow.didBecomeKeyNotification, object: window"))
    }
}

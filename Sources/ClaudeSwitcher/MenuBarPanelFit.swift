import AppKit
import SwiftUI
import SwitcherCore

/// Hangs the menu-bar panel from its top edge, as tall as its content (`PanelAnchor`). The
/// system's panel does not follow its content down: after the tall Usage tab it stayed as tall,
/// and a shorter tab was drawn in the middle of it, in the air below the menu bar.
struct HangsFromTheMenuBar: ViewModifier {
    /// The content's own height, as laid out.
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height = $0 }
            .background(PanelFit(height: height))
            // Until the window has followed, the content stands at its top, not in its middle.
            .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Gives the window it stands in the height it is told, keeping the window's top edge.
private struct PanelFit: NSViewRepresentable {
    let height: CGFloat

    func makeNSView(context: Context) -> FitView { FitView() }
    func updateNSView(_ view: FitView, context: Context) { view.fit(height) }

    final class FitView: NSView {
        private var wanted: CGFloat = 0

        func fit(_ height: CGFloat) {
            wanted = height
            apply()
        }

        /// The panel's window is there only once the panel has been opened. Opened again, the
        /// panel is fitted again: whatever size the system shows it at.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
            if let window {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(fitAgain), name: NSWindow.didBecomeKeyNotification, object: window)
            }
            apply()
        }

        @objc private func fitAgain(_ note: Notification) { apply() }

        private func apply() {
            guard let window, let frame = PanelAnchor.frame(window.frame, fitting: wanted) else { return }
            window.setFrame(frame, display: true)
        }
    }
}

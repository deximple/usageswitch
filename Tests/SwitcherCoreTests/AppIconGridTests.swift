import Foundation
import Testing
@testable import SwitcherCore

@Suite("An app icon's tile, not its canvas, fills the slot")
struct AppIconGridTests {
    @Test func anIconThatFillsAnEighteenPointSlotIsDrawnLargerThanTheSlot() {
        #expect(abs(AppIconGrid.drawSize(fillingSlot: 18) - 22.37) < 0.01)
    }

    @Test func theTileOfThatIconIsAsWideAsTheSlot() {
        for slot in [16.0, 18.0] {
            #expect(abs(AppIconGrid.drawSize(fillingSlot: slot) * AppIconGrid.tileShare - slot) < 0.0001)
        }
    }
}

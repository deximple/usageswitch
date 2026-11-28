import Foundation
import Testing
@testable import SwitcherCore

@Suite("A limit row keeps its identity from one reading to the next")
struct UsageRowIdentityTests {
    private let reset = Date(timeIntervalSince1970: 1_800_000_000)

    private func window(_ scope: String? = nil, minutes: Int?, used: Double, resetIn: TimeInterval = 3600) -> UsageWindow {
        UsageWindow(scope: scope, durationMinutes: minutes, usedPercent: used,
                    resetsAt: reset.addingTimeInterval(resetIn))
    }

    /// A row whose number or reset changed is the same row: that is what lets its bar move
    /// instead of being replaced.
    @Test func aNewReadingKeepsTheRowsIdentity() {
        let before = [window(minutes: 300, used: 20), window(minutes: 10_080, used: 55)]
        let after = [window(minutes: 300, used: 61, resetIn: 7200), window(minutes: 10_080, used: 58)]
        #expect(UsageRowIdentity.rows(before, among: before).map(\.id)
                == UsageRowIdentity.rows(after, among: after).map(\.id))
    }

    @Test func kindAndScopeTellRowsApart() {
        let windows = [window(minutes: 300, used: 10), window(minutes: 10_080, used: 10),
                       window("Gemini Models", minutes: 300, used: 10),
                       window("Gemini Models", minutes: 10_080, used: 10),
                       window("Claude Models", minutes: 10_080, used: 10)]
        let ids = UsageRowIdentity.rows(windows, among: windows).map(\.id)
        #expect(Set(ids).count == windows.count)
    }

    /// Two windows of one kind and scope still get an id each, by their order in the account.
    @Test func windowsThatShareKindAndScopeAreNumbered() {
        let first = window("Other", minutes: nil, used: 10)
        let second = window("Other", minutes: nil, used: 40)
        let ids = UsageRowIdentity.rows([first, second], among: [first, second]).map(\.id)
        #expect(Set(ids).count == 2)
        // The order in the account decides, so the ids survive new numbers.
        let later = [window("Other", minutes: nil, used: 15), window("Other", minutes: nil, used: 45)]
        #expect(UsageRowIdentity.rows(later, among: later).map(\.id) == ids)
    }

    /// Two windows equal in every field are still two rows: a list can't hold one id twice.
    @Test func windowsEqualInEveryFieldStillGetAnIdEach() {
        let twin = window("Other", minutes: nil, used: 0)
        let rows = UsageRowIdentity.rows([twin, twin], among: [twin, twin])
        #expect(Set(rows.map(\.id)).count == 2)
        // One of the twins shown alone takes the first place.
        let one = UsageRowIdentity.rows([twin], among: [twin, twin])
        #expect(one.map(\.id) == [rows[0].id])
    }

    /// A window that isn't among the account's still gets an id, and never one already in use.
    @Test func aWindowOutsideTheAccountGetsAnIdOfItsOwn() {
        let known = window(minutes: 300, used: 10)
        let stranger = window("Fable", minutes: 300, used: 10)
        let rows = UsageRowIdentity.rows([known, stranger, stranger], among: [known])
        #expect(Set(rows.map(\.id)).count == 3)
    }

    /// The menu shows a few of the account's windows: each keeps the id it has in the full list.
    @Test func aShownSubsetKeepsTheIdsOfTheFullList() {
        let session = window(minutes: 300, used: 10)
        let weekly = window(minutes: 10_080, used: 20)
        let scoped = window("Fable", minutes: 10_080, used: 30)
        let all = [session, weekly, scoped]
        let full = UsageRowIdentity.rows(all, among: all)
        let shown = UsageRowIdentity.rows([scoped, session], among: all)
        #expect(shown.map(\.window) == [scoped, session])
        #expect(shown.map(\.id) == [full[2].id, full[0].id])
    }
}

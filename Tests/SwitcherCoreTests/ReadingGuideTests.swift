import Foundation
import Testing
@testable import SwitcherCore

@Suite("How to read the list: five steps over a sample list, shown once")
struct ReadingGuideTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - The steps

    /// One thing a step: a row, the colours, the reset time, the account's line, the tabs.
    @Test func thereAreFiveStepsInOneOrder() {
        #expect(ReadingGuide.Step.allCases == [.row, .color, .resetTime, .accountLine, .tabs])
        #expect(ReadingGuide.Step.row.number == 1)
        #expect(ReadingGuide.Step.tabs.number == 5)
        #expect(ReadingGuide.Step.row.previous == nil)
        #expect(ReadingGuide.Step.row.next == .color)
        #expect(ReadingGuide.Step.accountLine.next == .tabs)
        #expect(ReadingGuide.Step.tabs.next == nil)
        #expect(ReadingGuide.Step.tabs.previous == .accountLine)
        #expect(ReadingGuide.Step.allCases.filter(\.isLast) == [.tabs])
    }

    /// Return, Enter, → and Space go on; ← goes back; Esc skips.
    @Test func theKeysThatMoveThroughTheGuide() {
        for key: UInt16 in [36, 76, 124, 49] {
            #expect(ReadingGuide.answer(toKeyCode: key) == .move(.next))
        }
        #expect(ReadingGuide.answer(toKeyCode: 123) == .move(.back))
        #expect(ReadingGuide.answer(toKeyCode: 53) == .move(.skip))
    }

    /// A key held down counts once. Its repeats are taken and do nothing: holding Return must not
    /// run through the steps and end the guide, which never starts by itself again.
    @Test func aHeldKeyMovesOnce() {
        for key: UInt16 in [36, 76, 124, 49, 123, 53] {
            #expect(ReadingGuide.answer(toKeyCode: key, isRepeat: true) == .taken)
        }
    }

    /// Tab is taken and does nothing. It would walk the keyboard's focus onto the controls under
    /// the cover, and Space is the guide's for the same reason: nothing under the guide can be
    /// acted on while it is open.
    @Test func tabDoesNotReachUnderTheCover() {
        #expect(ReadingGuide.answer(toKeyCode: 48) == .taken)
        #expect(ReadingGuide.answer(toKeyCode: 48, isRepeat: true) == .taken)
    }

    /// With ⌘, ⌃ or ⌥ a key is not the guide's — ⌘Q still quits — and neither is any other key.
    @Test func otherKeysAreNotTheGuides() {
        for key: UInt16 in [36, 76, 124, 49, 123, 53, 48, 12] {
            #expect(ReadingGuide.answer(toKeyCode: key, withCommandKeys: true) == .pass)
            #expect(ReadingGuide.answer(toKeyCode: key, withCommandKeys: true, isRepeat: true) == .pass)
        }
        for other: UInt16 in [0, 12, 15, 125, 126] {
            #expect(ReadingGuide.answer(toKeyCode: other) == .pass)
            #expect(ReadingGuide.answer(toKeyCode: other, isRepeat: true) == .pass)
        }
    }

    // MARK: - Shown once

    /// It starts on the first open and never again once it has been ended — also for someone who
    /// had the app before it existed, whose settings file has no word about it.
    @Test func itIsShownUntilItHasBeenEnded() throws {
        #expect(!SwitcherSettings().effectiveReadingGuideSeen)
        #expect(SwitcherSettings(readingGuideSeen: true).effectiveReadingGuideSeen)
        let older = try JSONDecoder().decode(SwitcherSettings.self, from: Data(#"{"showEmails":true}"#.utf8))
        #expect(!older.effectiveReadingGuideSeen)
        let saved = try JSONDecoder().decode(SwitcherSettings.self,
                                             from: JSONEncoder().encode(SwitcherSettings(readingGuideSeen: true)))
        #expect(saved.effectiveReadingGuideSeen)
    }

    // MARK: - What the steps say

    /// Every step has something to say in every language, with nothing left unfilled.
    @Test(arguments: AppLanguage.allCases)
    func everyStepHasItsTextInEveryLanguage(language: AppLanguage) {
        for step in ReadingGuide.Step.allCases {
            let paragraphs = ReadingGuide.text(for: step, language: language)
            #expect(!paragraphs.isEmpty)
            #expect(paragraphs.allSatisfy { !$0.isEmpty && !$0.contains("%") }, "\(language.rawValue) \(step): \(paragraphs)")
            let spoken = ReadingGuide.spokenTitle(for: step, language: language)
            #expect(spoken.contains(L10n.string(.guideTitle, language: language)))
            #expect(spoken.contains("\(step.number)") && spoken.contains("\(ReadingGuide.Step.allCases.count)"))
        }
    }

    /// The last step names the Usage tab and the settings item by the names the app shows them
    /// under, in that language.
    @Test(arguments: AppLanguage.allCases)
    func theLastStepUsesTheAppsOwnNames(language: AppLanguage) {
        let paragraphs = ReadingGuide.text(for: .tabs, language: language)
        #expect(paragraphs.count == 2)
        #expect(paragraphs[0].contains(L10n.string(.tabUsage, language: language)))
        #expect(paragraphs[1].contains(L10n.string(.guideTitle, language: language)))
    }

    /// The colour step shows the levels by the user's own warning line, each example at the level
    /// the list itself would give it.
    @Test(arguments: [70.0, 80.0, 90.0])
    func theLevelsFollowTheWarningLine(warnAt: Double) {
        let levels = ReadingGuide.levels(warnAt: warnAt, language: .en)
        #expect(levels.map(\.role) == [.ample, .warning, .critical, .exhausted])
        for level in levels {
            #expect(UsageBarPalette.role(usedPercent: Double(100 - level.left), warnAt: warnAt, stale: false) == level.role)
        }
        #expect(levels[1].caption.contains("\(Int(100 - warnAt))%"))
        #expect(levels[2].caption.contains("\(Int(UsageBarPalette.criticalLine(warnAt: warnAt)))%"))
        #expect(levels.map(\.left) == levels.map(\.left).sorted(by: >))
    }

    @Test func atTheUsualWarningLineTheLevelsAreTheDesignsExamples() {
        #expect(ReadingGuide.levels(warnAt: 80, language: .ko).map(\.left) == [62, 16, 8, 0])
        #expect(ReadingGuide.levels(warnAt: 80, language: .ko).map(\.caption)
            == ["여유", "20% 이하 · 주의", "10% 이하 · 위험", "다 씀"])
    }

    /// A warning line so low that no whole percent is left for a level leaves that level out.
    @Test func aLevelWithNoRoomIsLeftOut() {
        let levels = ReadingGuide.levels(warnAt: 99, language: .en)
        #expect(Set(levels.map(\.role)).count == levels.count)
        #expect(!levels.map(\.role).contains(.critical))
        #expect(levels.first?.role == .ample && levels.last?.role == .exhausted)
    }

    /// The reset step shows one time at each strength, far to near, as the list's own rule reads them.
    @Test func theResetScaleHasOneTimeAtEachStrength() {
        let scale = ReadingGuide.resetScale()
        #expect(scale.map(\.step) == [.far, .near, .nearer, .nearest])
        #expect(scale.map(\.text) == ["4d 8h", "2d 3h", "1h 12m", "59m"])
    }

    /// The page's example row is an ordinary one: plenty left, nothing marked, a reset worth reading.
    @Test func thePagesExampleRowIsAnOrdinaryRow() {
        let row = ReadingGuide.exampleRow(now: now)
        #expect(row.left == 62)
        #expect(row.role == .ample)
        #expect(row.marker == nil)
        #expect(row.verdict == nil)
        #expect(row.resetText == "1h 12m")
        #expect(row.resetEmphasis == .nearer)
    }

    // MARK: - Where the bubble stands

    private let menu = CGSize(width: 360, height: 600)

    /// The bubble stands right under what it points at, its notch touching the lit frame.
    @Test func theBubbleStandsUnderTheSpotWhenThereIsRoom() {
        let spot = CGRect(x: 14, y: 200, width: 332, height: 22)
        let placed = ReadingGuideLook.place(spot: spot, bubbleHeight: 120, in: menu)
        #expect(placed.below)
        // 4pt of lit frame and the 6pt notch under the spot; 320 wide, centred in the menu.
        #expect(placed.bubble == CGRect(x: 20, y: 232, width: 320, height: 120))
    }

    /// With no room under it the bubble goes above — it never covers what it points at.
    @Test func theBubbleGoesAboveWhenThereIsNoRoomBelow() {
        let spot = CGRect(x: 14, y: 400, width: 332, height: 150)
        let placed = ReadingGuideLook.place(spot: spot, bubbleHeight: 160, in: menu)
        #expect(!placed.below)
        #expect(placed.bubble == CGRect(x: 20, y: 230, width: 320, height: 160))
        #expect(!placed.bubble.intersects(spot))
    }

    /// The notch points at the spot and stays on the bubble's edge, clear of its corners.
    @Test func theNotchPointsAtTheSpotFromInsideTheBubblesEdge() {
        for spot in [CGRect(x: 14, y: 100, width: 60, height: 20), CGRect(x: 300, y: 100, width: 46, height: 20),
                     CGRect(x: 14, y: 100, width: 332, height: 20)] {
            let placed = ReadingGuideLook.place(spot: spot, bubbleHeight: 100, in: menu)
            let edge = (Double(placed.bubble.minX) + ReadingGuideLook.notchInset)
                ... (Double(placed.bubble.maxX) - ReadingGuideLook.notchInset)
            let middle = Double(spot.midX)
            #expect(edge.contains(placed.notchX))
            #expect(placed.notchX == min(max(middle, edge.lowerBound), edge.upperBound))
        }
    }

    /// A spot too tall to leave room on either side keeps the bubble inside the menu, on the side
    /// with more room.
    @Test func theBubbleStaysInsideTheMenu() {
        let spot = CGRect(x: 14, y: 150, width: 332, height: 380)
        let placed = ReadingGuideLook.place(spot: spot, bubbleHeight: 200, in: menu)
        #expect(placed.bubble.minY >= 0)
        #expect(placed.bubble.maxY <= menu.height)
        #expect(!placed.below)
    }

    /// A spot at the menu's very top or bottom puts the bubble on the other side of it.
    @Test func aSpotAtTheMenusEdgePutsTheBubbleOnTheOtherSide() {
        let top = ReadingGuideLook.place(spot: CGRect(x: 14, y: 0, width: 332, height: 24), bubbleHeight: 120, in: menu)
        #expect(top.below)
        #expect(top.bubble == CGRect(x: 20, y: 34, width: 320, height: 120))
        let bottom = ReadingGuideLook.place(spot: CGRect(x: 14, y: 576, width: 332, height: 24),
                                            bubbleHeight: 120, in: menu)
        #expect(!bottom.below)
        #expect(bottom.bubble == CGRect(x: 20, y: 446, width: 320, height: 120))
    }

    /// A bubble that cannot fit — taller than the menu, or placed before the menu has a size —
    /// starts at the top: its first line is never above the menu.
    @Test func aBubbleThatCannotFitStartsAtTheTop() {
        let spot = CGRect(x: 14, y: 200, width: 332, height: 22)
        #expect(ReadingGuideLook.place(spot: spot, bubbleHeight: 700, in: menu).bubble
            == CGRect(x: 20, y: 0, width: 320, height: 700))
        #expect(ReadingGuideLook.place(spot: .zero, bubbleHeight: 130, in: .zero).bubble
            == CGRect(x: -160, y: 0, width: 320, height: 130))
    }

    /// With nothing to point at, the bubble still stands — in the middle of the menu — so the
    /// guide can always be ended with the mouse.
    @Test func withNothingToLightTheBubbleStandsInTheMiddle() {
        #expect(ReadingGuideLook.placeAlone(bubbleHeight: 120, in: menu) == CGRect(x: 20, y: 240, width: 320, height: 120))
        #expect(ReadingGuideLook.placeAlone(bubbleHeight: 700, in: menu) == CGRect(x: 20, y: 0, width: 320, height: 700))
    }

    /// The lit frame reaches a little past what it lights; the rest is dimmed more on dark than on
    /// light, where the same black would bury the list.
    @Test func theDimAndTheLitFrame() {
        #expect(ReadingGuideLook.dim(dark: true) == 0.58)
        #expect(ReadingGuideLook.dim(dark: false) == 0.34)
        let lit = ReadingGuideLook.litFrame(around: [CGRect(x: 14, y: 100, width: 332, height: 22),
                                                     CGRect(x: 14, y: 122, width: 332, height: 22)])
        #expect(lit == CGRect(x: 10, y: 96, width: 340, height: 52))
        #expect(ReadingGuideLook.litFrame(around: []) == nil)
    }

    // MARK: - The sample list

    private var sample: ReadingGuide.Sample { ReadingGuide.sample(now: now, warnAt: 80) }

    private func account(_ id: String) throws -> UsageGlance.Account {
        try #require(sample.glance.providers.flatMap(\.accounts).first { $0.id == id })
    }

    private func row(_ spot: ReadingGuide.Spot) throws -> UsageBoardRow {
        guard case .limit(let accountID, let key) = spot else {
            throw Missing(what: "\(spot) is not a row")
        }
        return try #require(try account(accountID).groups.flatMap(\.limits).first { $0.row.key == key }?.row)
    }

    private struct Missing: Error { let what: String }

    /// Everything a step lights is on screen in the sample: a row that is shown, or the line of an
    /// account that has a line.
    @Test(arguments: ReadingGuide.Step.allCases)
    func everySpotOfAStepIsInTheSample(step: ReadingGuide.Step) throws {
        let spots = ReadingGuide.spots(for: step, in: sample)
        #expect(!spots.isEmpty)
        for spot in spots {
            switch spot {
            case .tabs:
                #expect(step == .tabs)
            case .accountLine(let id):
                let tool = try #require(sample.glance.providers.first { $0.accounts.contains { $0.id == id } })
                #expect(tool.showsAccountLines)
            case .limit:
                _ = try row(spot)
            }
        }
    }

    /// The first step points at one ordinary row: current, with room, nothing marked.
    @Test func theFirstStepPointsAtOneOrdinaryRow() throws {
        let spots = ReadingGuide.spots(for: .row, in: sample)
        #expect(spots.count == 1)
        let ordinary = try row(try #require(spots.first))
        #expect(ordinary.isCurrent)
        #expect(ordinary.marker == nil)
        #expect(ordinary.role == .ample)
    }

    /// The colours are shown on rows that have them: the lit accounts hold a critical limit and a
    /// spent one, beside limits with room.
    @Test func theColourStepLightsRowsOfDifferentLevels() throws {
        let roles = try ReadingGuide.spots(for: .color, in: sample).compactMap { spot -> UsageBarPalette.Role? in
            guard case .limit = spot else { return nil }
            return try row(spot).role
        }
        #expect(Set(roles).isSuperset(of: [.ample, .critical, .exhausted]))
        // Whole accounts are lit, their lines with their rows — never a column.
        #expect(ReadingGuide.spots(for: .color, in: sample).contains { if case .accountLine = $0 { true } else { false } })
    }

    /// The sample is drawn by the user's own warning line, as the legend in the colour step's
    /// bubble is. The row the step lights as nearly used up is the legend's own example, and no
    /// row of the sample is drawn at a level the legend would not give its number.
    @Test(arguments: [70.0, 80.0, 90.0])
    func theSampleFollowsTheUsersWarningLine(warnAt: Double) throws {
        let sample = ReadingGuide.sample(now: now, warnAt: warnAt)
        let all = sample.glance.providers.flatMap(\.accounts).flatMap(\.groups).flatMap(\.limits).map(\.row)
        for row in all {
            let left = try #require(row.left)
            #expect(row.role == UsageBarPalette.role(usedPercent: Double(100 - left), warnAt: warnAt, stale: false),
                    "\(left)% at a warning line of \(warnAt)")
        }
        let lit = ReadingGuide.spots(for: .color, in: sample).compactMap { spot -> UsageBoardRow? in
            guard case .limit(let account, let key) = spot else { return nil }
            return sample.glance.providers.flatMap(\.accounts).first { $0.id == account }?
                .groups.flatMap(\.limits).first { $0.row.key == key }?.row
        }
        let nearlyUsedUp = try #require(ReadingGuide.levels(warnAt: warnAt, language: .en).first { $0.role == .critical })
        #expect(lit.contains { $0.role == .critical && $0.left == nearlyUsedUp.left })
        #expect(Set(lit.map(\.role)).isSuperset(of: [.ample, .critical, .exhausted]))
        // The first step's row stays an ordinary one whatever the line.
        let first = try #require(ReadingGuide.spots(for: .row, in: sample).first)
        guard case .limit(let account, let key) = first else { return }
        let ordinary = try #require(sample.glance.providers.flatMap(\.accounts).first { $0.id == account }?
            .groups.flatMap(\.limits).first { $0.row.key == key }?.row)
        #expect(ordinary.role == .ample)
    }

    /// On a screen too short for the whole sample, the list is moved so that what the step lights
    /// starts at the top of what can be seen: its first spot. Then the whole group shows whenever
    /// there is room for it, which standing on a middle spot does not promise. The tabs are not
    /// in the list, so their step moves nothing.
    @Test(arguments: ReadingGuide.Step.allCases)
    func aStepSaysWhereTheListShouldStand(step: ReadingGuide.Step) {
        let spots = ReadingGuide.spots(for: step, in: sample)
        let target = ReadingGuide.scrollTarget(for: step, in: sample)
        if step == .tabs {
            #expect(target == nil)
        } else {
            #expect(target == spots.first)
        }
    }

    /// The colour step lights two accounts: the list stands at the first one's line, not at a row
    /// inside the group.
    @Test func theColourStepStandsAtItsFirstAccountsLine() {
        guard case .accountLine = ReadingGuide.scrollTarget(for: .color, in: sample) else {
            Issue.record("expected the first account's line")
            return
        }
    }

    /// The reset step lights rows whose reset times are written differently.
    @Test func theResetStepLightsRowsWithDifferentEmphasis() throws {
        let steps = try ReadingGuide.spots(for: .resetTime, in: sample).map { try row($0).resetEmphasis }
        #expect(steps.count >= 2)
        #expect(Set(steps).count >= 2)
        #expect(steps.allSatisfy { $0 != .plain })
    }

    /// The account-line step points at a line that has both things it explains: the in-use dot
    /// and a word at its end — here a verdict from a measured pace.
    @Test func theAccountLineStepPointsAtALineWithADotAndAWord() throws {
        let spots = ReadingGuide.spots(for: .accountLine, in: sample)
        guard spots.count == 1, case .accountLine(let id) = spots[0] else {
            Issue.record("expected one account line, got \(spots)")
            return
        }
        let line = try account(id)
        #expect(line.mark == .inUse)
        guard case .verdict(let verdict) = try #require(line.word).kind else {
            Issue.record("expected a verdict on the line")
            return
        }
        #expect(verdict.basis == .recentPace)
        #expect(verdict.stressed)
    }

    /// The sample also shows what the steps do not stop at, so the list looks like a real one:
    /// a pinned limit, accounts folded into one line, and the words for something to do.
    @Test func theSampleLooksLikeARealList() {
        let glance = sample.glance
        let accounts = glance.providers.flatMap(\.accounts)
        #expect(glance.providers.map(\.provider) == [.claude, .codex])
        #expect(glance.showsInUseLegend)
        #expect(glance.providers.contains { $0.foldedUnlinked >= 2 })
        #expect(accounts.flatMap(\.groups).flatMap(\.limits).contains { $0.row.pinned })
        let words = Set(accounts.compactMap(\.word?.kind).map { kind -> String in
            switch kind {
            case .verdict: "verdict"
            case .needsSignIn: "needsSignIn"
            case .apiBilling: "apiBilling"
            case .notLinked: "notLinked"
            }
        })
        #expect(words == ["verdict", "needsSignIn", "apiBilling", "notLinked"])
        // An address in the sample is masked like a real one, whatever the user's own setting.
        #expect(accounts.contains { $0.name.contains("@") })
        #expect(accounts.allSatisfy { $0.name == Privacy.maskEmails(in: $0.name) && !$0.name.contains("alex.kim") })
    }

    /// The sample is the same whenever it is made: its times are relative to now.
    @Test func theSampleDoesNotDependOnTheMoment() {
        let later = ReadingGuide.sample(now: now.addingTimeInterval(12_345), warnAt: 80)
        #expect(later.glance.providers.flatMap(\.accounts).map(\.word?.text)
            == sample.glance.providers.flatMap(\.accounts).map(\.word?.text))
        #expect(later.glance.providers.flatMap(\.accounts).flatMap(\.groups).flatMap(\.limits).map(\.row.resetText)
            == sample.glance.providers.flatMap(\.accounts).flatMap(\.groups).flatMap(\.limits).map(\.row.resetText))
    }
}

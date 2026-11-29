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

    // MARK: - The sample list

    private var sample: ReadingGuide.Sample { ReadingGuide.sample(now: now) }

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
        let later = ReadingGuide.sample(now: now.addingTimeInterval(12_345))
        #expect(later.glance.providers.flatMap(\.accounts).map(\.word?.text)
            == sample.glance.providers.flatMap(\.accounts).map(\.word?.text))
        #expect(later.glance.providers.flatMap(\.accounts).flatMap(\.groups).flatMap(\.limits).map(\.row.resetText)
            == sample.glance.providers.flatMap(\.accounts).flatMap(\.groups).flatMap(\.limits).map(\.row.resetText))
    }
}

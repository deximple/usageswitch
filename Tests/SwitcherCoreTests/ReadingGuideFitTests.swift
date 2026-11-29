import Foundation
import Testing
@testable import SwitcherCore

/// The reading guide's bubble and page: what stands on one line fits it in every shipped language.
/// The sentences themselves wrap, so they are not measured; the lines that must not wrap are.
@Suite("The reading guide fits its bubble and its page")
struct ReadingGuideFitTests {
    private typealias Look = UsageGlanceLook

    private static let small = TextStyle(size: 11)
    /// The room inside the bubble.
    private static let bubble = ReadingGuideLook.bubbleWidth - 2 * ReadingGuideLook.bubblePadding
    private static let warnLevels = [70.0, 80.0, 90.0]

    // MARK: - The bubble

    /// "2 / 5", then Skip and Next: one line. The buttons are the app's small ones — 11pt with
    /// 10pt of padding either side at the widest look.
    @Test(arguments: AppLanguage.allCases)
    func theBubblesControlsFitOneLine(language: AppLanguage) {
        func text(_ key: L10nKey) -> String { L10n.string(key, language: language) }
        func button(_ key: L10nKey) -> Double { Self.small.width(of: text(key)) + 20 }
        let counter = TextStyle(size: 11, monospacedDigits: true).width(of: "5 / 5")
        let skip = TextStyle(size: 11.5).width(of: text(.guideSkip))
        #expect(counter + 12 + 8 + skip + 12 + button(.guideNext) <= Self.bubble, "\(language.rawValue)")
        #expect(counter + 12 + 8 + button(.guideDone) <= Self.bubble, "\(language.rawValue)")
    }

    /// The colour step's legend: a short bar, the number cell, then what the level is called — on
    /// one line, at every warning line the settings offer.
    @Test(arguments: AppLanguage.allCases)
    func theLevelsCaptionFitsBesideItsBar(language: AppLanguage) {
        let room = Self.bubble - 96 - Look.gap - Look.numberWidth - Look.gap
        for warnAt in Self.warnLevels {
            for level in ReadingGuide.levels(warnAt: warnAt, language: language) {
                let needed = Self.small.width(of: level.caption)
                #expect(needed <= room, "\(language.rawValue) '\(level.caption)' needs \(needed.rounded())pt of \(room)")
            }
        }
    }

    /// The reset step's scale: the two ends and the four times between them, at the boldest any of
    /// them is drawn, with at least 6pt between neighbours.
    @Test(arguments: AppLanguage.allCases)
    func theResetScaleFitsOneLine(language: AppLanguage) {
        let bold = TextStyle(size: Look.resetSize, weight: .bold, monospacedDigits: true)
        let times = ReadingGuide.resetScale().map { bold.width(of: $0.text) }.reduce(0, +)
        let ends = Self.small.width(of: L10n.string(.guideFar, language: language))
            + Self.small.width(of: L10n.string(.guideNear, language: language))
        #expect(ends + times + 5 * 6 <= Self.bubble, "\(language.rawValue)")
        // The same scale stands on the page, which is wider.
        #expect(Self.bubble <= Look.contentWidth)
    }

    // MARK: - The page

    /// On the page the levels stand on the list's own grid: where the level starts in the name
    /// column, what it is called in the reset column — which a longer word may leave toward the
    /// number, by no more than the gap before it.
    @Test(arguments: AppLanguage.allCases)
    func theLevelsStandOnTheListsGrid(language: AppLanguage) {
        let name = TextSlot(width: Look.nameWidth, style: TextStyle(size: Look.nameSize))
        for warnAt in Self.warnLevels {
            for level in ReadingGuide.levels(warnAt: warnAt, language: language) {
                let label = level.threshold ?? level.word
                #expect(name.fit(label) == .fits, "\(language.rawValue): \(name.describe(label))")
                let word = Self.small.width(of: level.word)
                #expect(word <= Look.resetWidth + Look.gap, "\(language.rawValue) '\(level.word)' is \(word.rounded())pt")
            }
        }
    }

    /// The picture of the tabs: four equal cells across the page, each holding its tab's name.
    @Test(arguments: AppLanguage.allCases)
    func theTabNamesFitTheirCells(language: AppLanguage) {
        let cell = TextSlot(width: (Look.contentWidth - 4) / 4 - 8, style: TextStyle(size: 12, weight: .semibold))
        for key in [L10nKey.tabUsage, .tabAPI, .tabClaude, .tabCodex] {
            let text = L10n.string(key, language: language)
            #expect(cell.fit(text) == .fits, "\(language.rawValue): \(cell.describe(text))")
        }
    }

    /// The page's headings and its two buttons each fit one line.
    @Test(arguments: AppLanguage.allCases)
    func thePagesHeadingsAndFooterFitOneLine(language: AppLanguage) {
        func text(_ key: L10nKey) -> String { L10n.string(key, language: language) }
        let heading = TextSlot(width: Look.contentWidth, style: TextStyle(size: 12, weight: .semibold))
        for key in [L10nKey.guidePageColor, .guidePageReset, .guidePageAccount, .guidePageTabs] {
            #expect(heading.fit(text(key)) == .fits, "\(language.rawValue): \(heading.describe(text(key)))")
        }
        // The row's heading shares its line with the two column names.
        let columns = max(Self.small.width(of: text(.usageColumnLeft)), Look.numberWidth) + Look.gap
            + max(Self.small.width(of: text(.usageColumnReset)), Look.resetWidth)
        #expect(heading.style.width(of: text(.guidePageRow)) + Look.gap + columns <= Look.contentWidth,
                "\(language.rawValue)")
        // The title stands alone on its line where the note about the examples goes under it.
        #expect(TextStyle(size: 14, weight: .semibold).width(of: text(.guidePageTitle)) <= Look.contentWidth,
                "\(language.rawValue)")
        #expect(Self.small.width(of: text(.guidePageSampleNote)) <= Look.contentWidth, "\(language.rawValue)")
        // "Walk through it again ›" and Close.
        let replay = TextStyle(size: 11.5).width(of: text(.guidePageReplay)) + 3 + 8
        let close = TextStyle(size: 12, weight: .semibold).width(of: text(.uiClose)) + 28
        #expect(replay + Look.gap + close <= Look.contentWidth, "\(language.rawValue)")
    }

    /// The tag beside the list's title during the guide: the title, the tag and the two column
    /// names share the header line.
    @Test(arguments: AppLanguage.allCases)
    func theSampleTagFitsTheHeader(language: AppLanguage) {
        func text(_ key: L10nKey) -> String { L10n.string(key, language: language) }
        let columns = max(Self.small.width(of: text(.usageColumnLeft)), Look.numberWidth) + Look.gap
            + max(Self.small.width(of: text(.usageColumnReset)), Look.resetWidth)
        let needed = TextStyle(size: 14, weight: .semibold).width(of: text(.usageListTitle)) + Look.gap
            + Self.small.width(of: text(.guideSampleTag)) + Look.gap + columns
        #expect(needed <= Look.contentWidth, "\(language.rawValue) needs \(needed.rounded())pt")
    }

    /// A pin marks a limit pinned for the menu bar. It does not say the menu bar shows it: a
    /// limit chosen in Settings comes first, and of several pins the menu bar shows one.
    @Test(arguments: AppLanguage.allCases)
    func thePinIsNotSaidToBeWhatTheMenuBarShows(language: AppLanguage) {
        let caption = L10n.string(.guidePagePin, language: language)
        let overstated = ["The limit shown in the menu bar", "메뉴 막대에 보이는 한도", "メニューバーに表示する上限",
                          "El límite que se muestra en la barra de menús", "显示在菜单栏中的限额"]
        #expect(!overstated.contains(caption), "\(language.rawValue)")
        #expect(caption.contains(L10n.string(.usagePinnedA11y, language: language).prefix(2)), "\(language.rawValue)")
    }

    // MARK: - An example is not the user's

    private static func source(_ name: String) throws -> String {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ClaudeSwitcher")
        return try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    }

    /// A row of the example list or of the page is a picture: it offers no Pin, which would save
    /// a limit that does not exist to the user's settings.
    @Test func anExampleRowCannotBePinned() throws {
        let rows = try Self.source("UsageGlanceViews.swift")
        #expect(rows.contains("if !isExample {"))
        #expect(rows.contains("UsageGlanceRow(row: limit.row, provider: account.usage.provider, indent: indent,"))
        #expect(rows.contains("isExample: isExample)"))
        #expect(try Self.source("ReadingGuidePage.swift")
            .contains("UsageGlanceRow(row: example, provider: .codex, isExample: true)"))
        #expect(try Self.source("Views.swift").contains("tabs: tabs, isExample: true)"))
    }

    /// "Show my limits" shows them: finishing the guide leaves the menu on the Usage tab, whatever
    /// tab it was started from. Skipping leaves the tab alone.
    @Test func finishingTheGuideShowsTheList() throws {
        let menu = try Self.source("Views.swift")
        #expect(menu.contains("if guide.step.isLast { tabs.tab = .usage }"))
        #expect(menu.contains("onSkip: { model.endReadingGuide() }"))
    }

    /// The guide moves its example list to what a step lights, by Core's rule, and the example is
    /// drawn by the user's warning line in the menu and on the page alike.
    @Test func theExampleListFollowsTheStepAndTheWarningLine() throws {
        let menu = try Self.source("Views.swift")
        #expect(menu.contains("ReadingGuide.scrollTarget(for:"))
        #expect(menu.contains("proxy.scrollTo(target, anchor: .top)"))
        #expect(!menu.contains("ReadingGuide.sample(now: Date())"))
        #expect(!(try Self.source("ReadingGuidePage.swift")).contains("ReadingGuide.sample(now: now)"))
    }
}

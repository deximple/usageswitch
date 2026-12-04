import Foundation
import Testing
@testable import SwitcherCore

/// The menu's list on its grid (`UsageGlanceLook`): what stands in each cell fits it, in every
/// shipped language, at the strongest weight the cell is ever drawn in.
@Suite("The menu's list fits its grid")
struct UsageGlanceFitTests {
    private typealias Look = UsageGlanceLook

    private static let number = TextStyle(size: Look.numberSize, weight: .bold, monospacedDigits: true)
    private static let reset = TextSlot(width: Look.resetWidth,
                                        style: TextStyle(size: Look.resetSize, weight: .bold, monospacedDigits: true))
    private static let word = TextStyle(size: Look.wordSize, weight: .bold)
    private static let small = TextStyle(size: 11)

    /// "Session", "Weekly", … — every window kind, found by key so a new kind is covered.
    private static let windowNameKeys = L10nKey.allCases.filter {
        $0.rawValue.hasPrefix("usage.win.") && $0 != .usageWinScope
    }

    // MARK: - The grid

    /// The four columns and the gaps between them are the menu's width exactly, so every bar starts
    /// at the same 0 and ends at the same 100.
    @Test func theColumnsFillTheMenuExactly() {
        #expect(Look.nameWidth + Look.barWidth + Look.numberWidth + Look.resetWidth + 3 * Look.gap
            == Look.contentWidth)
        // A bar of 0…100 is read accurately from about 80pt up.
        #expect(Look.barWidth >= 80)
        #expect(Look.limitIndent > Look.markSlot)
    }

    // MARK: - What is left

    /// A level's mark stands beside a number of two digits at most: the warning line is never
    /// above half. A full "100%" has the column to itself, and "not current" is a clock and a dash.
    @Test func theNumberColumnHoldsEveryMarkWithItsNumber() throws {
        #expect(Self.number.width(of: "100%") <= Look.numberWidth)
        let marker = TextStyle(size: Look.markerSize)
        for symbol in UsageBarPalette.Role.allCases.compactMap(\.symbol) {
            let width = try #require(marker.width(ofSymbol: symbol), "no symbol \(symbol)")
            let needed = width + Look.markerGap + Self.number.width(of: "50%")
            #expect(needed <= Look.numberWidth, "\(symbol) + 50% needs \(needed)pt")
        }
        let clock = try #require(marker.width(ofSymbol: "clock"))
        #expect(clock + Look.markerGap + Self.number.width(of: "—") <= Look.numberWidth)
    }

    // MARK: - The reset

    /// Every reset the menu can print for a limit of up to a month, at its boldest: `5m`, `23h 59m`,
    /// `30d 23h`. The column never shrinks or cuts a time.
    @Test func everyCountdownFitsTheResetColumnAtItsBoldest() {
        let now = Date(timeIntervalSince1970: 0)
        var seen = Set<String>()
        var tooWide: [String] = []
        for minute in 1...(31 * 24 * 60) {
            let text = UsageText.compactCountdown(to: now.addingTimeInterval(Double(minute) * 60), from: now)
            guard seen.insert(text).inserted, Self.reset.fit(text) != .fits else { continue }
            tooWide.append(Self.reset.describe(text))
        }
        #expect(seen.count > 2000)
        #expect(tooWide.isEmpty, "\(tooWide.count) resets do not fit, e.g. \(tooWide.prefix(3))")
    }

    /// A longer limit (a yearly plan) is never cut or shrunk either: the time keeps its trailing
    /// edge and reaches back into the gap before the column, no farther.
    @Test func aYearLongCountdownStaysInsideTheGapBeforeItsColumn() {
        let now = Date(timeIntervalSince1970: 0)
        for day in 32...366 {
            let text = UsageText.compactCountdown(to: now.addingTimeInterval(Double(day * 24 + 23) * 3600), from: now)
            #expect(Self.reset.style.width(of: text) <= Look.resetWidth + Look.gap, "\(Self.reset.describe(text))")
        }
    }

    @Test(arguments: AppLanguage.allCases)
    func nowFitsTheResetColumn(language: AppLanguage) {
        let text = L10n.string(.usageNow, language: language)
        #expect(Self.reset.fit(text) == .fits, "\(language.rawValue): \(Self.reset.describe(text))")
    }

    // MARK: - The header

    @Test(arguments: AppLanguage.allCases)
    func theColumnNamesFitTheirColumns(language: AppLanguage) {
        let left = TextSlot(width: Look.numberWidth + Look.gap, style: Self.small)
        let reset = TextSlot(width: Look.resetWidth, style: Self.small)
        let leftText = L10n.string(.usageColumnLeft, language: language)
        let resetText = L10n.string(.usageColumnReset, language: language)
        #expect(left.fit(leftText) == .fits, "\(language.rawValue): \(left.describe(leftText))")
        #expect(reset.fit(resetText) == .fits, "\(language.rawValue): \(reset.describe(resetText))")
    }

    // MARK: - Names

    /// Under an account the name column gives up the indent. A limit's kind still fits it whole,
    /// with the pin behind it.
    @Test(arguments: AppLanguage.allCases)
    func aLimitsKindFitsUnderAnAccountWithItsPin(language: AppLanguage) throws {
        let pin = try #require(TextStyle(size: Look.pinSize).width(ofSymbol: "pin.fill"))
        let slot = TextSlot(width: Look.nameWidth - Look.limitIndent - pin - 3, style: TextStyle(size: Look.nameSize))
        #expect(Self.windowNameKeys.count >= 5)
        for key in Self.windowNameKeys {
            let text = L10n.string(key, language: language)
            #expect(slot.fit(text) == .fits, "\(language.rawValue) \(key.rawValue): \(slot.describe(text))")
        }
    }

    /// A limit named by its scope ("Cursor Models") may shrink a little under an account, never
    /// lose characters. Scopes that several limits share are captions, not names.
    @Test(arguments: UIStringFitTests.scopes.filter { !UIStringFitTests.captionScopes.contains($0) })
    func aScopeIsNotCutInTheNameColumn(scope: String) {
        let whole = TextSlot(width: Look.nameWidth, style: TextStyle(size: Look.nameSize), minimumScale: 0.85)
        let indented = TextSlot(width: Look.nameWidth - Look.limitIndent, style: TextStyle(size: Look.nameSize),
                                minimumScale: 0.85)
        #expect(whole.fit(scope) == .fits, "\(whole.describe(scope))")
        #expect(indented.fit(scope) != .truncates, "\(indented.describe(scope))")
    }

    /// A model's caption shares its line with a verdict when there is no account line to carry it.
    @Test(arguments: AppLanguage.allCases)
    func aCaptionAndTheLongestVerdictShareOneLine(language: AppLanguage) throws {
        let arrow = try #require(TextStyle(size: Look.pinSize).width(ofSymbol: "arrow.down.right"))
        let caption = try #require(UIStringFitTests.captionScopes.map(Self.small.width(of:)).max())
        let verdicts = Self.windowNameKeys.map {
            L10n.string(.usageVerdictShort, language: language, [L10n.string($0, language: language), "11d 23h"])
        }
        let widest = try #require(verdicts.map(Self.word.width(of:)).max())
        let needed = caption + Look.gap + arrow + 3 + widest
        #expect(needed <= Look.contentWidth, "\(language.rawValue) needs \(needed.rounded())pt of \(Look.contentWidth)")
    }

    // MARK: - The word at a heading's end

    /// The word is never cut: the name gives way to it. Even the longest verdict — the longest
    /// kind name with the longest time, bold — leaves a name column's width for the name.
    @Test(arguments: AppLanguage.allCases)
    func theLongestVerdictLeavesRoomForAName(language: AppLanguage) throws {
        let arrow = try #require(TextStyle(size: Look.pinSize).width(ofSymbol: "arrow.down.right"))
        let room = Look.contentWidth - Look.markSlot - Look.gap - Look.nameWidth
        for key in Self.windowNameKeys {
            let text = L10n.string(.usageVerdictShort, language: language,
                                   [L10n.string(key, language: language), "11d 23h"])
            let needed = arrow + 3 + Self.word.width(of: text)
            #expect(needed <= room, "\(language.rawValue): '\(text)' needs \(needed)pt of \(room)pt")
        }
    }

    @Test(arguments: AppLanguage.allCases)
    func theStateWordsLeaveRoomForAName(language: AppLanguage) {
        let room = Look.contentWidth - Look.markSlot - Look.gap - Look.nameWidth
        for key in [L10nKey.usageLockRequired, .usageNotLinkedWord, .usageAPIBilled] {
            let text = L10n.string(key, language: language)
            #expect(Self.word.width(of: text) <= room, "\(language.rawValue): '\(text)'")
        }
    }

    // MARK: - A tool's heading

    /// With one account the tool's heading carries that account's word, and the word stays whole:
    /// the icon and its gap, the name, one gap, the word. Where the whole name would be cut there,
    /// the short one stands instead — "Grok Build" for "Grok Build (Cursor)" — and that one fits
    /// beside the longest verdict its limits can bring.
    @Test(arguments: AppLanguage.allCases)
    func grokBuildFitsBesideItsLongestVerdict(language: AppLanguage) throws {
        let arrow = try #require(TextStyle(size: Look.pinSize).width(ofSymbol: "arrow.down.right"))
        let title = TextStyle(size: 14, weight: .semibold)
        let name = UsageText.providerShortName(.cursor)
        let limits = [L10n.string(.usageWinMonthly, language: language),
                      CursorUsageParser.cursorModelsScope, CursorUsageParser.otherModelsScope]
        for limit in limits {
            let verdict = L10n.string(.usageVerdictShort, language: language, [limit, "11d 23h"])
            let room = Look.contentWidth - MenuLimitRow.nestStep - Look.gap - (arrow + 3 + Self.word.width(of: verdict))
            #expect(title.width(of: name) <= room,
                    "\(language.rawValue): '\(name)' is \(title.width(of: name).rounded())pt beside '\(verdict)', room \(room.rounded())pt")
        }
    }

    // MARK: - Lines that open another place

    @Test(arguments: AppLanguage.allCases)
    func theFoldedLinesFitOneLine(language: AppLanguage) {
        let slot = TextSlot(width: Look.contentWidth - Look.limitIndent - 12, style: Self.small)
        for key in [L10nKey.usageUnlinkedFolded, .usageMoreLimits] {
            let text = L10n.string(key, language: language, [99])
            #expect(slot.fit(text) == .fits, "\(language.rawValue): \(slot.describe(text))")
        }
    }
}

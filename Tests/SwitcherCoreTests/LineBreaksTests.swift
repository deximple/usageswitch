import Foundation
import Testing
@testable import SwitcherCore

@Suite("A wrapped line never starts with a separator")
struct LineBreaksTests {
    private let nbsp = "\u{00A0}"

    @Test func aMiddleDotStaysWithTheWordBeforeIt() {
        #expect(LineBreaks.bindSeparators("Codex · Work · GPT-6 Astra")
                == "Codex\(nbsp)· Work\(nbsp)· GPT-6 Astra")
    }

    @Test func anEmDashStaysWithTheWordBeforeIt() {
        #expect(LineBreaks.bindSeparators("Codex · API key — not reporting")
                == "Codex\(nbsp)· API key\(nbsp)— not reporting")
    }

    /// The break moves to after the separator, where the ordinary space still is.
    @Test func theSpaceAfterTheSeparatorStaysBreakable() {
        let bound = LineBreaks.bindSeparators("주간 69% 남음 · 속도 정보는 아직 없음")
        #expect(bound.contains("·\u{0020}"))
        #expect(!bound.contains("\u{0020}·"))
    }

    @Test func textWithoutSeparatorsIsUntouched() {
        for text in ["", "사용량을 알리지 않습니다", "a·b", "well-known", "1 – 2"] {
            #expect(LineBreaks.bindSeparators(text) == text)
        }
    }

    @Test func bindingTwiceChangesNothingMore() {
        let once = LineBreaks.bindSeparators("A · B — C")
        #expect(LineBreaks.bindSeparators(once) == once)
    }

    /// Every language writes its separators the same way, so the one rule covers every string.
    @Test(arguments: AppLanguage.allCases)
    func everyStringsSeparatorsAreBound(language: AppLanguage) {
        var separated = 0
        for text in L10n.table(for: language).values {
            let bound = LineBreaks.bindSeparators(text)
            #expect(!bound.contains("\u{0020}·"))
            #expect(!bound.contains("\u{0020}—"))
            if bound != text { separated += 1 }
        }
        // The Guide's lines are where it matters: the table has them.
        #expect(separated > 10)
    }
}

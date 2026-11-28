import SwiftUI
import SwitcherCore

/// Limits on course to empty before they reset, one line each. A measured pace carries a
/// warning mark and full-strength text — never colour alone; a window's own average stays
/// neutral, since it is an estimate from one reading, not a slope.
struct GuideOutlookView: View {
    let lines: [SuggestionText.OutlookLine]

    var body: some View {
        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if line.basis == .recentPace {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.usageWarn)
                        .accessibilityHidden(true)
                }
                Text(wrapping: line.text)
                    .foregroundStyle(line.basis == .recentPace ? Theme.ink : Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 12))
        }
    }
}

/// Plain secondary lines: a lighter combination for a draining account, or tools the
/// catalog can't rank that still have room.
struct GuideNoteLines: View {
    let lines: [String]

    var body: some View {
        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
            Text(wrapping: line).font(.system(size: 12)).foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The Guide's "why": the lines for a missing pick, then the folded comparison — every weighed
/// account in rank order and every account left out with the limit in its way. Text only;
/// nothing here switches, opens or signs in.
struct GuideBasisView: View {
    let explanation: SuggestionText.Explanation
    @Binding var expanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gapTight) {
            ForEach(Array(explanation.empty.enumerated()), id: \.offset) { index, line in
                Text(wrapping: line).font(.system(size: index == 0 ? 13 : 12))
                    .foregroundStyle(index == 0 ? Theme.ink : Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !explanation.compared.isEmpty || !explanation.leftOut.isEmpty {
                // With no pick there is no suggestion to explain — the fold is just the left-out list.
                DisclosureGroup(L10n.t(explanation.compared.isEmpty ? .suggestionBasisLeftOut
                                                                    : .suggestionBasisTitle),
                                isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: Theme.gapTight) {
                        ForEach(Array(explanation.compared.enumerated()), id: \.offset) { index, line in
                            row(Text("\(index + 1). ").monospacedDigit() + Text(wrapping: line),
                                tint: index == 0 ? Theme.ink : Theme.inkMuted)
                        }
                        if !explanation.leftOut.isEmpty {
                            if !explanation.compared.isEmpty {
                                Text(L10n.t(.suggestionBasisLeftOut))
                                    .font(Theme.eyebrow).foregroundStyle(Theme.inkMuted)
                                    .padding(.top, Theme.gapTight)
                            }
                            ForEach(Array(explanation.leftOut.enumerated()), id: \.offset) { _, text in
                                row(Text(wrapping: text), tint: Theme.inkMuted)
                            }
                        }
                        if !explanation.compared.isEmpty {
                            row(Text(L10n.t(.suggestionBasisNote)), tint: Theme.inkMuted)
                                .padding(.top, Theme.gapTight)
                            // The ranking comes from the catalog built into this version: say how old it is.
                            if let date = ModelCatalogDate.text(language: L10n.language) {
                                row(Text(L10n.t(.usageCatalogAsOf, date)), tint: Theme.inkMuted)
                            }
                        }
                    }
                    .padding(.top, Theme.gapTight)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(Theme.caption).foregroundStyle(Theme.inkMuted)
            }
        }
    }

    private func row(_ text: Text, tint: Color) -> some View {
        text.font(Theme.caption).foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The date of the model catalog built into this version, read once. Prices in the API tab and the
/// Guide's ranking both come from it, and neither changes until the app is updated.
enum ModelCatalogDate {
    private static let factsDate = (try? SuggestionCatalog.bundled())?.factsDate

    static func text(language: AppLanguage) -> String? {
        factsDate.flatMap { UsageText.catalogDate($0, language: language) }
    }
}

import SwiftUI
import SwitcherCore

/// "How to read the list" on one page: what the guide's steps say, all at once, for looking it up
/// later. Opened from ⚙︎ in the menu. It explains with the list's own rows and lines, not with
/// descriptions of them — every example here is drawn by the view the list uses, from values made
/// by the list's rules — and says once, at the top, that the values are examples.
struct ReadingGuidePage: View {
    /// The user's warning line: the levels are shown by it.
    let warnAt: Double
    /// Walks through the steps again.
    let onReplay: () -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var scheme

    private typealias Look = UsageGlanceLook

    var body: some View {
        // Fixed while the page is open: an example that counts down would be one more thing to explain.
        let now = Date()
        let sample = ReadingGuide.sample(now: now, warnAt: warnAt)
        VStack(alignment: .leading, spacing: Theme.gapRow) {
            VStack(alignment: .leading, spacing: Theme.gapTight) {
                // Beside the title where both fit on one line; under it where they do not.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        title
                        Spacer(minLength: Look.gap)
                        sampleNote
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        title
                        sampleNote
                    }
                }
                Text(wrapping: L10n.t(.guidePageLead)).font(Theme.body).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            row(ReadingGuide.exampleRow(now: now))
            levels
            resetScale
            accountLine(sample)
            tabs
            Divider()
            HStack {
                Button(action: onReplay) {
                    HStack(spacing: 3) {
                        Text(L10n.t(.guidePageReplay))
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .font(Theme.caption).foregroundStyle(Theme.inkMuted)
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                Button(L10n.t(.uiClose), action: onClose)
                    .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false))
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private var title: some View {
        Text(L10n.t(.guidePageTitle)).font(Theme.title).foregroundStyle(Theme.ink)
            .lineLimit(1).fixedSize()
            .accessibilityAddTraits(.isHeader)
    }

    private var sampleNote: some View {
        Text(L10n.t(.guidePageSampleNote)).font(Theme.small).foregroundStyle(Theme.inkMuted)
            .lineLimit(1).fixedSize()
    }

    private func heading(_ key: L10nKey) -> some View {
        Text(L10n.t(key)).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink)
            .accessibilityAddTraits(.isHeader)
    }

    /// A caption under a part of an example. It wraps where a language needs more room: a caption
    /// that is cut explains nothing.
    private func caption(_ key: L10nKey, alignment: TextAlignment = .leading) -> some View {
        Text(wrapping: L10n.t(key)).font(Theme.small).foregroundStyle(Theme.inkMuted)
            .multilineTextAlignment(alignment)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - One row

    /// The row, then under each of its parts what that part is.
    private func row(_ example: UsageBoardRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Look.gap) {
                heading(.guidePageRow)
                Spacer(minLength: 0)
                Group {
                    Text(L10n.t(.usageColumnLeft)).lineLimit(1).fixedSize()
                        .frame(width: Look.numberWidth, alignment: .trailing)
                    Text(L10n.t(.usageColumnReset)).lineLimit(1).fixedSize()
                        .frame(width: Look.resetWidth, alignment: .trailing)
                }
                .font(Theme.small).foregroundStyle(Theme.inkMuted)
                .accessibilityHidden(true)
            }
            UsageGlanceRow(row: example, provider: .codex, isExample: true)
            // Each caption under its own part: the name, the bar with its number, the reset.
            HStack(alignment: .top, spacing: Look.gap) {
                caption(.guidePageRowName).frame(width: Look.nameWidth, alignment: .leading)
                caption(.guidePageRowLeft)
                    .frame(width: Look.barWidth + Look.gap + Look.numberWidth - 44, alignment: .leading)
                Spacer(minLength: 0)
                caption(.guidePageRowReset, alignment: .trailing)
                    .frame(width: Look.resetWidth + 44, alignment: .trailing)
            }
        }
    }

    // MARK: - Colour

    /// The levels on the list's own grid: where the level starts in the name column, what it is
    /// called in the reset column.
    private var levels: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(.guidePageColor).padding(.bottom, 2)
            ForEach(ReadingGuide.levels(warnAt: warnAt), id: \.role) { level in
                HStack(spacing: Look.gap) {
                    Text(level.threshold ?? (level.role == .exhausted ? "0%" : level.word))
                        .font(.system(size: Look.nameSize)).foregroundStyle(Theme.inkMuted)
                        .lineLimit(1)
                        .frame(width: Look.nameWidth, alignment: .leading)
                    UsageBar(left: level.left, role: level.role, height: Look.barHeight)
                        .frame(width: Look.barWidth)
                    UsageGlanceNumber(left: level.left, role: level.role,
                                      marker: level.role == .ample ? nil : .level(level.role))
                        .frame(width: Look.numberWidth)
                    Text(level.role == .ample ? "" : level.word)
                        .font(Theme.small).foregroundStyle(Theme.inkMuted)
                        .lineLimit(1).fixedSize()
                        .frame(width: Look.resetWidth, alignment: .trailing)
                }
                .frame(height: Look.rowHeight)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(level.left)%, \(level.caption)"))
            }
        }
    }

    // MARK: - Reset time

    private var resetScale: some View {
        VStack(alignment: .leading, spacing: 4) {
            heading(.guidePageReset)
            HStack(spacing: 0) {
                Text(L10n.t(.guideFar)).font(Theme.small).foregroundStyle(Theme.inkMuted)
                ForEach(ReadingGuide.resetScale(), id: \.text) { example in
                    Spacer(minLength: 6)
                    UsageGlanceResetTime(text: example.text, step: example.step)
                }
                Spacer(minLength: 6)
                Text(L10n.t(.guideNear)).font(Theme.small).foregroundStyle(Theme.inkMuted)
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - The account's line

    /// The line from the sample list that has both a dot and a word, then the two marks a row can
    /// carry that the steps do not stop at.
    @ViewBuilder
    private func accountLine(_ sample: ReadingGuide.Sample) -> some View {
        let spots = ReadingGuide.spots(for: .accountLine, in: sample)
        let line = sample.glance.providers.flatMap(\.accounts).first { account in
            spots.contains(.accountLine(account.id))
        }
        VStack(alignment: .leading, spacing: 2) {
            heading(.guidePageAccount)
            if let line {
                UsageGlanceAccountLabel(account: line)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(line.spokenLine))
            }
            // Side by side under the dot and under the word; one under the other where a
            // language's words are too long for that.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Look.gap) {
                    caption(.guidePageDot).lineLimit(1).fixedSize()
                    Spacer(minLength: Look.gap)
                    caption(.guidePageVerdict).lineLimit(1).fixedSize()
                }
                VStack(alignment: .leading, spacing: 2) {
                    caption(.guidePageDot)
                    caption(.guidePageVerdict, alignment: .trailing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.bottom, 4)
            mark(caption: .guidePageNotCurrent) {
                Image(systemName: "clock").font(.system(size: Look.markerSize))
                Text(verbatim: "—").font(.system(size: Look.numberSize, weight: .bold))
            }
            mark(caption: .guidePagePin) {
                Image(systemName: "pin.fill").font(.system(size: Look.pinSize))
            }
        }
    }

    private func mark(caption key: L10nKey, @ViewBuilder _ glyph: () -> some View) -> some View {
        HStack(spacing: Look.gap) {
            HStack(spacing: Look.markerGap) { glyph() }
                .foregroundStyle(Theme.inkMuted)
                .frame(width: 34, alignment: .leading)
                .accessibilityHidden(true)
            Text(wrapping: L10n.t(key)).font(Theme.small).foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 18)
    }

    // MARK: - Tabs

    /// The chosen tab of the picture: lighter than its track in dark, white on it in light, as the
    /// real control shows it.
    private var chosenTab: Color {
        scheme == .dark ? Theme.ink.opacity(0.22) : Theme.surfaceRaised
    }

    /// The four tabs as a picture — the first one chosen, as on the list — with what each is for.
    private var tabs: some View {
        let names: [(title: L10nKey, use: L10nKey)] = [
            (.tabUsage, .guidePageTabUsage), (.tabAPI, .guidePageTabAPI),
            (.tabClaude, .guidePageTabClaude), (.tabCodex, .guidePageTabCodex),
        ]
        return VStack(alignment: .leading, spacing: 4) {
            heading(.guidePageTabs)
            HStack(spacing: 0) {
                ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                    Text(L10n.t(name.title))
                        .font(.system(size: 12, weight: index == 0 ? .semibold : .regular))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 22)
                        .background(index == 0 ? chosenTab : .clear, in: RoundedRectangle(cornerRadius: 5))
                }
            }
            .padding(2)
            .background(Theme.chipWell, in: RoundedRectangle(cornerRadius: 7))
            .accessibilityHidden(true)
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                    Text(wrapping: L10n.t(name.use))
                        .font(Theme.small).foregroundStyle(Theme.inkMuted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(Text("\(L10n.t(name.title)): \(L10n.t(name.use))"))
                }
            }
        }
    }
}

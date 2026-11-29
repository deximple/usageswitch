import AppKit
import SwiftUI
import SwitcherCore

/// The menu's usage list. What it shows — which lines, which word, which limits — is a value made
/// in Core (`UsageGlance`); this view draws it on one grid (`UsageGlanceLook`), so every bar starts
/// and ends at the same place down the list.
struct UsageGlanceList: View {
    let glance: UsageGlance
    @ObservedObject var model: UsageModel
    @ObservedObject var settings: SwitcherModel
    @ObservedObject var tabs: TabSelection

    private typealias Look = UsageGlanceLook

    var body: some View {
        VStack(alignment: .leading, spacing: Look.providerGap) {
            ForEach(glance.providers) { tool in
                VStack(alignment: .leading, spacing: 0) {
                    providerLine(tool).padding(.bottom, 6)
                    ForEach(tool.accounts) { account in
                        if tool.showsAccountLines {
                            accountLine(account)
                                .padding(.top, account.id == tool.accounts.first?.id ? 0 : Look.accountGap)
                        }
                        accountBody(account, indent: tool.showsAccountLines ? Look.limitIndent : 0)
                    }
                    if tool.foldedUnlinked > 0 { foldedLine(tool) }
                }
            }
        }
    }

    // MARK: - Headings

    /// The tool's line. With one account there is no account line: this one carries that account's
    /// word and opens its Details.
    @ViewBuilder
    private func providerLine(_ tool: UsageGlance.Provider) -> some View {
        let only = tool.showsAccountLines ? nil : tool.accounts.first
        let line = HStack(spacing: Theme.providerIconGap) {
            ProviderIcon(provider: tool.provider, size: Theme.providerIcon)
                .frame(width: Theme.providerIcon, height: Theme.providerIcon)
            Text(UsageText.providerName(tool.provider))
                .font(Theme.title).foregroundStyle(Theme.ink)
                .lineLimit(1)
            Spacer(minLength: Look.gap)
            if let word = only?.word { wordLabel(word, help: only?.wordHelp) }
        }
        if let only {
            Button { AppDelegate.shared?.showUsageDetail(id: only.id) } label: { line.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .help(L10n.t(.uiDetails))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(only.word.map { "\(UsageText.providerName(tool.provider)), \($0.text)" }
                                         ?? UsageText.providerName(tool.provider)))
                // What to do about the word where there is one to act on; else where the line goes.
                .accessibilityHint(Text(only.wordHelp ?? L10n.t(.uiDetails)))
                .accessibilityAddTraits(.isHeader)
        } else {
            // VoiceOver's rotor moves tool by tool.
            line.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
        }
    }

    /// One account: the mark's place, the name, and at the end the one word there is to act on.
    /// The whole line opens the account's Details.
    private func accountLine(_ account: UsageGlance.Account) -> some View {
        Button { AppDelegate.shared?.showUsageDetail(id: account.id) } label: {
            HStack(spacing: 0) {
                // The slot keeps its width with nothing in it, so every account's name starts on one line.
                Color.clear.frame(width: Look.markSlot, height: 1)
                    .overlay(alignment: .leading) { mark(account.mark) }
                // The name gives way before the word does: the word is what there is to do.
                Text(account.name)
                    .font(.system(size: Look.accountNameSize, weight: account.mark == .inUse ? .semibold : .regular))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: Look.gap)
                if let word = account.word { wordLabel(word, help: account.wordHelp) }
            }
            .frame(height: Look.accountLineHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L10n.t(.uiDetails))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(account.spokenLine))
        .accessibilityHint(Text(account.wordHelp ?? L10n.t(.uiDetails)))
    }

    @ViewBuilder
    private func mark(_ mark: UsageGlance.Mark?) -> some View {
        switch mark {
        case .inUse:
            Circle().fill(Theme.environmentActive).frame(width: Look.dot, height: Look.dot)
        case .attention:
            // Wider than the dot: it hangs a little into the margin so it does not touch the name.
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: Look.markerSize)).foregroundStyle(Theme.usageWarn)
                .fixedSize()
                .offset(x: -Look.attentionOverhang)
        case nil:
            EmptyView()
        }
    }

    /// The word at a heading's end. A verdict is body ink with its arrow — the warning colours say
    /// only how much is left — and bold when it is as near as a bold reset; something to do is
    /// bold; what there is only to know is quiet.
    private func wordLabel(_ word: UsageGlance.Word, help: String?) -> some View {
        let quiet = word.kind == .notLinked || word.kind == .apiBilling
        return HStack(spacing: 3) {
            if case .verdict = word.kind {
                Image(systemName: "arrow.down.right")
                    .font(.system(size: Look.pinSize, weight: .semibold))
            }
            Text(word.text)
        }
        .font(.system(size: Look.wordSize, weight: word.stressed ? .bold : .regular))
        .foregroundStyle(quiet ? Theme.inkMuted : Theme.ink)
        .lineLimit(1).fixedSize()
        .help(help ?? "")
    }

    // MARK: - Under an account

    @ViewBuilder
    private func accountBody(_ account: UsageGlance.Account, indent: Double) -> some View {
        ForEach(account.groups) { group in
            if let caption = group.caption {
                HStack(spacing: Look.gap) {
                    Text(caption).font(Theme.small).foregroundStyle(Theme.inkMuted)
                        .lineLimit(1).truncationMode(.tail)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    if let word = group.word { wordLabel(word, help: nil) }
                }
                .frame(height: Look.accountLineHeight)
                .padding(.leading, indent)
            }
            ForEach(group.limits) { limit in
                UsageGlanceRow(row: limit.row, provider: account.usage.provider, indent: indent)
            }
        }
        if account.moreLimits > 0 {
            link(L10n.t(.usageMoreLimits, account.moreLimits), spoken: account.spokenName) {
                AppDelegate.shared?.showUsageDetail(id: account.id)
            }
            .padding(.leading, indent)
        }
        switch account.closing {
        case .connect:
            HStack(spacing: 8) {
                Button(L10n.t(.uiConnectUsage)) {
                    SettingsMenu.enableUsageConnection(account.usage.provider, model: settings, usage: model)
                }
                .buttonStyle(ActionButtonStyle(tint: Theme.quietAccent, prominent: false, small: true))
                .accessibilityLabel(Text("\(account.spokenName), \(L10n.t(.uiConnectUsage))"))
                // A tool the user doesn't use leaves the list; ⚙︎ › Usage Connections brings it back.
                Button(L10n.t(.uiConnectUsageHide)) {
                    settings.hideUsageConnection(account.usage.provider)
                    model.applyConsent(settings.enabledUsageProviders, hidden: settings.hiddenUsageProviders)
                }
                .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false, small: true))
                .accessibilityLabel(Text("\(account.spokenName), \(L10n.t(.uiConnectUsageHide))"))
            }
            .padding(.leading, indent).padding(.top, Theme.gapTight)
        case .note(let text, let failure):
            // The rows above already carry the mark that says the numbers are not current; this
            // line says why. A failure reads at full strength, an expected silence quietly.
            Text(wrapping: text)
                .font(Theme.small).foregroundStyle(failure ? Theme.ink : Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, indent).padding(.vertical, 3)
        case nil:
            EmptyView()
        }
    }

    /// Saved accounts with nothing to show, on one line that goes where they can be connected.
    private func foldedLine(_ tool: UsageGlance.Provider) -> some View {
        link(L10n.t(.usageUnlinkedFolded, tool.foldedUnlinked), spoken: UsageText.providerName(tool.provider)) {
            if tool.provider == .claude { tabs.tab = .claude }
        }
        .padding(.leading, Look.markSlot)
        .accessibilityHint(Text(L10n.t(.usageNotLinkedGroup)))
    }

    /// A line that opens another place says so with `›`.
    private func link(_ text: String, spoken context: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(text)
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .font(Theme.small).foregroundStyle(Theme.inkMuted)
            .frame(height: Look.accountLineHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(context), \(text)"))
    }
}

/// One limit in the menu: name · bar · what is left · time to the reset. What each cell says is
/// the row's value (`UsageBoardRow`); this view places it on the grid.
struct UsageGlanceRow: View {
    let row: UsageBoardRow
    let provider: UsageProvider
    var indent: Double = 0

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private typealias Look = UsageGlanceLook

    var body: some View {
        HStack(spacing: Look.gap) {
            name.frame(width: Look.nameWidth - indent, alignment: .leading)
            // A reading that changes while the row is on screen moves the bar to its new length
            // and level; a row that appears is drawn where it stands.
            UsageBar(left: row.left, role: row.role, height: Look.barHeight)
                .frame(width: Look.barWidth)
                .motion(.value, value: row.left)
                .motion(.value, value: row.role)
            number.frame(width: Look.numberWidth)
            reset.frame(width: Look.resetWidth, alignment: .trailing)
        }
        .padding(.leading, indent)
        .frame(height: Look.rowHeight)
        .help(row.summary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.summary)
        .contextMenu {
            Button(row.pinned ? L10n.t(.usageUnpin) : L10n.t(.usagePin)) { AppModel.usage.togglePin(row.key) }
        }
    }

    /// The pin trails the name, so every limit's name starts on the same line.
    private var name: some View {
        HStack(spacing: 3) {
            Text(row.label)
                .font(.system(size: Look.nameSize)).foregroundStyle(row.isCurrent ? Theme.ink : Theme.inkMuted)
                .lineLimit(1).truncationMode(.tail)
                .minimumScaleFactor(provider == .gemini ? 0.8 : 0.85)
            if row.pinned {
                Image(systemName: "pin.fill").font(.system(size: Look.pinSize)).foregroundStyle(Theme.inkMuted)
            }
        }
    }

    /// The level's mark stands at the column's leading edge whatever the number's width, so the
    /// marks line up down the list; the number is against the trailing edge.
    private var number: some View {
        HStack(spacing: Look.markerGap) {
            if let marker = row.marker {
                // The used-up ring is drawn in outline, so it gets the weight the filled glyphs have.
                Image(systemName: marker.symbol)
                    .font(.system(size: Look.markerSize, weight: row.role == .exhausted ? .bold : .regular))
                    .foregroundStyle(tint(of: marker))
                    .transition(.opacity)
            }
            Spacer(minLength: 0)
            // A new number is there at once — never rolled or faded through values that were not read.
            Text(row.left.map { "\($0)%" } ?? "—")
                .font(.system(size: Look.numberSize, weight: .bold).monospacedDigit())
                .foregroundStyle(row.isCurrent ? Theme.ink : Theme.inkMuted)
                .lineLimit(1).fixedSize()
                .animation(nil, value: row.left)
        }
        .motion(.swap, value: row.marker?.symbol)
    }

    /// The nearer the reset, the stronger its time is written: brightness and weight, never a colour.
    private var reset: some View {
        let step = row.resetEmphasis
        let opacity = step.inkOpacity(dark: scheme == .dark, increasedContrast: contrast == .increased)
        return Text(row.resetText)
            .font(.system(size: Look.resetSize, weight: step.isBold ? .bold : .regular).monospacedDigit())
            .foregroundStyle(opacity.map { Theme.ink.opacity($0) } ?? Theme.inkMuted)
            .lineLimit(1).fixedSize()
    }

    private func tint(of marker: UsageBoardRow.Marker) -> Color {
        switch marker {
        case .notCurrent: Theme.inkMuted
        case .level(let role): Theme.usageMarker(role)
        case .runsOutEarly: Theme.usageWarn
        }
    }
}

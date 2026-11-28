import AppKit
import SwiftUI
import SwitcherCore

/// A status line that never rides on color alone: the marker carries the color, the text
/// stays at full reading contrast.
struct UsageNote: View {
    enum Tone { case neutral, warning, failure }
    let text: String
    var tone: Tone = .neutral

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            switch tone {
            case .neutral: EmptyView()
            case .warning:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.usageWarn)
                    .accessibilityHidden(true)
            case .failure:
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.usageCritical)
                    .accessibilityHidden(true)
            }
            Text(wrapping: text).foregroundStyle(tone == .neutral ? Theme.inkMuted : Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(Theme.small)
    }
}

/// List title plus the Guide disclosure, kept OUT of the scrolling body in both hosts so the
/// control stays reachable no matter how long the account list grows.
struct UsageListHeader: View {
    @ObservedObject var model: UsageModel
    @ObservedObject var settings: SwitcherModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var quietSignalVisible: Bool {
        SuggestionQuietSignal.shouldShow(enabled: settings.suggestionQuietSignal,
            guideExpanded: model.guideExpanded,
            topCandidateID: model.suggestionCandidateIdentity(),
            activeCandidateIDs: model.activeSuggestionCandidateIdentities())
    }

    var body: some View {
        HStack {
            Text(L10n.t(.usageListTitle))
                .font(Theme.title).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button {
                model.toggleGuide(reduceMotion: reduceMotion)
            } label: {
                HStack(spacing: 4) {
                    Text(L10n.t(.usageSegGuide))
                    if quietSignalVisible {
                        Circle().fill(Theme.current).frame(width: 5, height: 5)
                            .accessibilityLabel(Text(L10n.t(.suggestionAvailable)))
                    }
                    // One chevron that turns, so the open and closed marks are the same mark.
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(model.guideExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .font(Theme.caption).foregroundStyle(Theme.inkMuted)
                .frame(minWidth: 28, minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.usages.isEmpty)
            .accessibilityLabel(quietSignalVisible
                ? L10n.t(.usageSegGuide) + ", " + L10n.t(.suggestionAvailable)
                : L10n.t(.usageSegGuide))
            .accessibilityValue(model.guideExpanded ? L10n.t(.usageGuideExpandedA11y)
                                                    : L10n.t(.usageGuideCollapsedA11y))
        }
    }
}

/// Last read / next refresh state plus the refresh control — fixed chrome, not scroll content.
struct UsageFooter: View {
    @ObservedObject var model: UsageModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            HStack {
                // The two lines keep their place while a read runs and the notice stands in
                // front of them: the footer, and the menu with it, keeps one height.
                ZStack(alignment: .leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let lastRead = model.usages.map(\.readAt).max() {
                            Text(UsageText.updatedAgo(readAt: lastRead, now: context.date))
                                .font(Theme.small).foregroundStyle(Theme.inkMuted)
                        }
                        Text(model.nextRefresh.timeIntervalSince(context.date) < 60
                            ? L10n.t(.usageRefreshingSoon)
                            : L10n.t(.usageNextUpdate,
                                     UsageText.countdown(to: model.nextRefresh, from: context.date)))
                            .font(Theme.small).foregroundStyle(Theme.inkMuted)
                    }
                    .opacity(model.isRefreshing ? 0 : 1)
                    .accessibilityHidden(model.isRefreshing)
                    if model.isRefreshing {
                        Text(L10n.t(.usageRefreshing)).font(Theme.small).foregroundStyle(Theme.inkMuted)
                            .transition(.opacity)
                    }
                }
                .motion(.swap, value: model.isRefreshing)
                Spacer()
                UsageRefreshButton(model: model)
            }
        }
    }
}

/// The Usage tab body, shared by the main window and the menu (`compact`). Guide shows one
/// conservative next-account candidate with its comparison folded away, shown only while the
/// header's Guide disclosure is open; the list of every account by provider is always shown.
/// The header and footer live outside this scrollable body.
struct UsageContent: View {
    @ObservedObject var model: UsageModel
    @ObservedObject var settings: SwitcherModel
    @ObservedObject var codex: CodexModel
    @ObservedObject var tabs: TabSelection
    @State private var confirmingUrgentMode = false
    @State private var taskDraft = SliderDraft()
    var compact = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: Theme.gapGroup) {
                if presentations.isEmpty {
                    emptyState
                } else {
                    if model.guideExpanded {
                        // The guide is an aside folded into the list: one hairline closes it.
                        VStack(alignment: .leading, spacing: Theme.gapRow) {
                            guide(now: context.date)
                            Divider()
                        }
                        .transition(.reveal)
                    }
                    allUsage(now: context.date)
                }
            }
        }
        .onAppear { model.recordSuggestionShownIfNeeded() }
        .onChange(of: model.guideExpanded) { _, expanded in
            if expanded { model.recordSuggestionShownIfNeeded() }
        }
        // Data-driven keys only: a Date()-computed key ran the suggestion engine on every body pass.
        .onChange(of: model.usages) { _, _ in model.recordSuggestionShownIfNeeded() }
        .onChange(of: model.pace) { _, _ in model.recordSuggestionShownIfNeeded() }
        .onChange(of: settings.suggestionMode) { _, _ in model.recordSuggestionShownIfNeeded() }
        .onChange(of: settings.suggestionTask) { _, _ in model.recordSuggestionShownIfNeeded() }
        .onChange(of: settings.suggestionUrgentUntil) { _, _ in model.recordSuggestionShownIfNeeded() }
        .onChange(of: settings.usageWarnPercent) { _, _ in model.recordSuggestionShownIfNeeded() }
        .alert(L10n.t(.suggestionUrgentTitle), isPresented: $confirmingUrgentMode) {
            Button(L10n.t(.uiCancel), role: .cancel) {}
            Button(L10n.t(.suggestionUrgentConfirm)) {
                settings.setSuggestionMode(
                    .urgent,
                    urgentUntil: SuggestionMode.urgentExpiry(usages: model.usages, now: Date()),
                    snapshot: model.suggestionUsageSnapshot())
            }
        } message: {
            Text(L10n.t(.suggestionUrgentMessage))
        }
    }

    /// No readings yet: show the refreshing state while a read runs, else the plain empty copy —
    /// never a healthy-looking list. Independent of the Guide disclosure.
    @ViewBuilder
    private var emptyState: some View {
        Group {
            if model.isRefreshing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.t(.usageRefreshing)).font(Theme.body).foregroundStyle(Theme.inkMuted)
                }
            } else {
                // What the list is waiting for, said where its first row would stand: no
                // illustration, and the way back for a tool the user hid only when there is one.
                VStack(alignment: .leading, spacing: Theme.gapTight) {
                    Text(L10n.t(.usageEmptyTitle)).font(Theme.body).foregroundStyle(Theme.ink)
                    Text(wrapping: L10n.t(.usageEmptyHint))
                    if !settings.hiddenUsageProviders.isEmpty {
                        Text(wrapping: L10n.t(.usageEmptyHidden, L10n.t(.uiSettings),
                                              L10n.t(.uiUsageConnections)))
                    }
                }
                .font(.system(size: 12)).foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Confirmed execution environment, shown small next to the account — never guessed:
    /// the Claude collector only sees the current CLI sign-in; registered Codex homes are the
    /// ones the App can open. Neither implies the other environment doesn't exist.
    private func environment(of usage: AccountUsage) -> String? {
        environmentBadge(presentations.first { $0.id == usage.id })
    }

    /// One billing line per account: subscription name+plan, API key billed elsewhere, or a
    /// bare plan that doesn't guess the auth class. Unknown with no plan shows nothing.
    @ViewBuilder
    private func billing(of usage: AccountUsage) -> some View {
        switch usage.authentication {
        case .subscription:
            if let plan = UsageText.planName(usage.plan) {
                Text(plan).font(Theme.caption).foregroundStyle(Theme.inkMuted)
            }
        case .apiKey:
            Text("API").font(Theme.caption).foregroundStyle(Theme.inkMuted)
        case .unknown:
            if let plan = UsageText.planName(usage.plan) {
                Text(plan)
                    .font(Theme.caption).foregroundStyle(Theme.inkMuted)
            }
        }
    }

    // MARK: - Guide

    /// What needs attention before any suggestion: one line per account or window, naming the provider.
    private func attention(now: Date) -> [UsageAttention.Line] {
        UsageAttention.lines(model.usages, label: currentLabel, warnAt: Double(settings.usageWarnPercent),
                             now: now, held: { model.heldBarRole($0, $1) })
    }

    @ViewBuilder
    private func guide(now: Date) -> some View {
        let suggestion = model.suggestionResult(now: now)
        let explanation = model.suggestionExplanation(now: now, label: currentLabel)
        let otherTools = model.suggestionOtherToolLines(now: now, label: currentLabel)
        let resetTickets = model.suggestionResetTicketLines(now: now, label: currentLabel)
        let proposals = UsageGuidance.proposals(model.suggestionUsages(now: now), now: now,
                                                warnAt: Double(settings.usageWarnPercent))
        let items = attention(now: now)
        VStack(alignment: .leading, spacing: Theme.gapRow) {
            suggestionControls
            if model.usages.isEmpty && model.isRefreshing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.t(.usageRefreshing)).font(Theme.body).foregroundStyle(Theme.inkMuted)
                }
            } else {
                ForEach(items, id: \.id) { item in
                    UsageNote(text: item.text, tone: item.warn ? .warning : .neutral)
                }
                GuideOutlookView(lines: model.suggestionOutlookLines(now: now, label: currentLabel))
                GuideNoteLines(lines: model.suggestionLighterLines(now: now, label: currentLabel))
                if let headline = explanation?.headline {
                    Text(wrapping: headline).font(.system(size: 13)).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let situation = explanation?.situation {
                        Text(wrapping: situation).font(.system(size: 12)).foregroundStyle(Theme.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let budget = model.suggestionBudgetLine(now: now) {
                        Text(wrapping: budget).font(.system(size: 12)).foregroundStyle(Theme.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let target = model.suggestionSwitchTarget(now: now) {
                        Button(L10n.t(.uiActionSwitchTo, SwitcherModel.displayLabel(target))) {
                            settings.requestConfirmedSwitch(target)
                        }
                        .buttonStyle(ActionButtonStyle())
                    }
                } else if SuggestionGuideFallback.shouldShowLegacyProposal(for: suggestion),
                          let proposal = proposals.first,
                          let usage = model.usages.first(where: { $0.id == proposal.usageID }) {
                    proposalBlock(proposal, usage: usage, now: now)
                }
                if let explanation {
                    GuideBasisView(explanation: explanation, expanded: $model.guideBasisExpanded)
                }
                GuideNoteLines(lines: resetTickets)
                GuideNoteLines(lines: otherTools)
                claudeRow(now: now)
                if explanation?.headline == nil && explanation?.empty.isEmpty != false
                    && otherTools.isEmpty && resetTickets.isEmpty
                    && proposals.isEmpty && items.isEmpty && claudeUsage == nil {
                    Text(L10n.t(.usageGuideNone)).font(Theme.body).foregroundStyle(Theme.inkMuted)
                }
            }
        }
    }

    private var suggestionControls: some View {
        VStack(alignment: .leading, spacing: Theme.gapTight) {
            Picker(L10n.t(.suggestionModeLabel), selection: Binding(
                get: { settings.effectiveSuggestionMode(now: Date()) },
                set: { mode in
                    if mode == .urgent {
                        confirmingUrgentMode = true
                    } else {
                        settings.setSuggestionMode(mode, snapshot: model.suggestionUsageSnapshot())
                    }
                })) {
                    ForEach(SuggestionMode.allCases, id: \.self) { mode in
                        Text(modeName(mode)).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel(Text(L10n.t(.suggestionModeLabel)))
            // End labels sit under the track: beside it, a long label wrapped and squeezed it.
            VStack(spacing: 0) {
                // A drag is saved when it ends; arrow keys and VoiceOver change it without one.
                Slider(value: Binding(
                    get: { taskDraft.value ?? settings.suggestionTask },
                    set: { if let value = taskDraft.set($0) { saveTask(value) } }), in: 0...1,
                    onEditingChanged: { editing in
                        if let value = taskDraft.editingChanged(editing) { saveTask(value) }
                    })
                    .accessibilityLabel(Text(L10n.t(.suggestionTaskLabel)))
                HStack {
                    Text(L10n.t(.suggestionTaskSimple))
                    Spacer(minLength: 8)
                    Text(L10n.t(.suggestionTaskReasoning))
                }
                .font(Theme.small).foregroundStyle(Theme.inkMuted).lineLimit(1)
            }
        }
    }

    private func saveTask(_ value: Double) {
        settings.setSuggestionTask(value, snapshot: model.suggestionUsageSnapshot())
    }

    private func modeName(_ mode: SuggestionMode) -> String {
        switch mode {
        case .saver: L10n.t(.suggestionModeSaver)
        case .balanced: L10n.t(.suggestionModeBalanced)
        case .focus: L10n.t(.suggestionModeFocus)
        case .urgent: L10n.t(.suggestionModeUrgent)
        }
    }

    /// Small header → account name → billing → limiting window + remaining + reset → action.
    /// No boxes, no badges: the comparison folds away and every percent shown is REMAINING.
    private func proposalBlock(_ proposal: UsageGuidance.Proposal, usage: AccountUsage,
                               now: Date) -> some View {
        let accessibilityContext =
            "\(UsageText.providerName(usage.provider)), \(currentLabel(usage))"
        return VStack(alignment: .leading, spacing: Theme.gapTight) {
            Text(proposal.isRecommendation ? L10n.t(.usageGuideCandidate)
                                           : L10n.t(.usageGuideReading))
                .font(Theme.eyebrow).foregroundStyle(Theme.inkMuted)
            HStack(spacing: 6) {
                ProviderIcon(provider: usage.provider)
                Text(UsageText.providerName(usage.provider))
                    .font(Theme.caption).foregroundStyle(Theme.inkMuted)
                if let env = environment(of: usage) {
                    Text("· \(env)").font(Theme.caption).foregroundStyle(Theme.inkMuted)
                }
            }
            Text(currentLabel(usage))
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
                .lineLimit(2)
            billing(of: usage)
            HStack {
                Text(UsageText.name(of: proposal.window))
                    .font(.system(size: 12)).foregroundStyle(Theme.ink)
                Spacer()
                Text(UsageText.left(proposal.window))
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink)
            }
            Group {
                if let resetsAt = proposal.window.resetsAt {
                    if resetsAt > now {
                        Text(resetsAt.timeIntervalSince(now) < 60
                            ? L10n.t(.usageRefreshingSoon)
                            : L10n.t(.usageResetsIn, UsageText.countdown(to: resetsAt, from: now)))
                    } else {
                        UsageNote(text: L10n.t(.usageRefreshNeeded), tone: .warning)
                    }
                }
            }
            .font(Theme.caption).foregroundStyle(Theme.inkMuted)
            HStack {
                Spacer()
                Button(L10n.t(.uiDetails)) {
                    AppDelegate.shared?.showUsageDetail(id: usage.id)
                }
                .buttonStyle(ActionButtonStyle())
                .accessibilityLabel(Text("\(accessibilityContext), \(L10n.t(.uiDetails))"))
            }
            DisclosureGroup(L10n.t(.usageGuideBasis)) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(proposal.windows, id: \.self) { window in
                        HStack {
                            Text(UsageText.name(of: window)).font(.system(size: 12))
                                .foregroundStyle(Theme.ink)
                            Spacer()
                            Text(UsageText.left(window)).font(.system(size: 12))
                                .foregroundStyle(Theme.inkMuted)
                        }
                    }
                    Text(L10n.t(.usageGuideCompared, proposal.comparedCount,
                                model.usages.filter {
                                    $0.provider == proposal.provider
                                    && $0.authentication == .subscription }.count))
                        .font(Theme.caption).foregroundStyle(Theme.inkMuted)
                    Text(L10n.t(.usageGuideRatioNote))
                        .font(Theme.caption).foregroundStyle(Theme.inkMuted)
                    if proposal.plansDiffer {
                        Text(L10n.t(.usageGuidePlansDiffer))
                            .font(Theme.caption).foregroundStyle(Theme.inkMuted)
                    }
                }
                .padding(.top, 4)
            }
            .font(Theme.caption).foregroundStyle(Theme.inkMuted)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(accessibilityContext))
    }

    /// The Claude reading of the current Code CLI sign-in: its limits, never a switch suggestion.
    /// It belongs to a saved account only when the CLI itself said so (`ClaudeDefaultCLI`).
    private var claudeUsage: AccountUsage? {
        model.usages.first { $0.provider == .claude }
    }

    @ViewBuilder
    private func claudeRow(now: Date) -> some View {
        if let usage = claudeUsage {
            VStack(alignment: .leading, spacing: Theme.gapTight) {
                Text(L10n.t(.usageClaudeSource)).font(Theme.eyebrow).foregroundStyle(Theme.inkMuted)
                if usage.state == .ok || !usage.windows.isEmpty {
                    ForEach(UsageRowIdentity.rows(usage.windows.filter { $0.scope == nil },
                                                  among: usage.windows)) { row in
                        limitRow(usage, row.window, now: now)
                    }
                    if let reason = UsageText.reason(for: usage) { UsageNote(text: reason) }
                } else if let reason = UsageText.reason(for: usage) {
                    UsageNote(text: reason)
                }
            }
        }
    }

    // MARK: - All Usage

    /// Accounts in collector order (Claude, then Codex, then Cursor), grouped by provider.
    private var presentations: [UsageAccountPresentation] {
        model.presentations(claude: settings.status, codex: codex.status, now: Date())
    }

    private func currentLabel(_ usage: AccountUsage) -> String {
        guard let presentation = presentations.first(where: { $0.id == usage.id }) else {
            return model.label(of: usage)
        }
        return displayedName(presentation, fallback: usage)
    }

    private var providerGroups: [(UsageProvider, [AccountUsage])] {
        let rows = presentations
        return UsageProvider.allCases.compactMap { provider in
            let usages = rows.filter { $0.usage.provider == provider }.map(\.usage)
            return usages.isEmpty ? nil : (provider, usages)
        }
    }

    @ViewBuilder
    private func allUsage(now: Date) -> some View {
        VStack(alignment: .leading, spacing: Theme.gapGroup) {
            ForEach(providerGroups, id: \.0) { provider, usages in
                VStack(alignment: .leading, spacing: Theme.gapTight) {
                    HStack(spacing: Theme.providerIconGap) {
                        ProviderIcon(provider: provider, size: Theme.providerIcon)
                            .frame(width: Theme.providerIcon, height: Theme.providerIcon)
                        Text(UsageText.providerName(provider))
                            .font(Theme.title).foregroundStyle(Theme.ink)
                    }
                    .padding(.bottom, Theme.gapTight)
                    // VoiceOver's rotor moves provider by provider.
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    // The provider's accounts stand one step in, and so do the hairlines between
                    // them: what belongs to the provider reads as belonging to it.
                    VStack(alignment: .leading, spacing: Theme.gapTight) {
                        ForEach(usages) { usage in
                            accountBlock(usage, now: now, among: usages.count,
                                         presentation: presentations.first { $0.id == usage.id })
                            if usage.id != usages.last?.id { Divider().padding(.vertical, Theme.gapTight) }
                        }
                        // Why some accounts show no limits, and what to do about it: said once
                        // for the provider, not under every account it is true of.
                        if usages.contains(where: { usage in
                            isUnlinked(usage, presentations.first { $0.id == usage.id })
                        }) {
                            Divider().padding(.vertical, Theme.gapTight)
                            UsageNote(text: L10n.t(.usageNotLinkedGroup))
                        }
                    }
                    .padding(.leading, Theme.nestStep)
                }
            }
        }
    }

    private func limitRow(_ usage: AccountUsage, _ window: UsageWindow, now: Date) -> some View {
        UsageBarRow(usage: usage, window: window, settings: settings, now: now, compact: compact,
                    pace: model.pace[UsagePriority.key(usage, window)],
                    held: model.heldBarRole(usage, window))
    }

    /// One account: label + billing + confirmed environment + plan, then its windows —
    /// remaining share on a plain bar. Non-reporting accounts stay listed; nothing disappears.
    private func accountBlock(_ usage: AccountUsage, now: Date, among count: Int,
                              presentation p: UsageAccountPresentation? = nil) -> some View {
        let p = p ?? presentations.first { $0.id == usage.id }
        // A registered row whose first reading is still on its way says so, not "not reporting".
        let awaiting = p.map {
            UsagePresentations.awaitsFirstRead($0, readings: model.usages, refreshing: model.isRefreshing,
                                               boundClaudeAccountIDs: Set(model.claudeBindings.map(\.accountId)),
                                               codexInstalled: model.installations.contains { $0.provider == .codex })
        } ?? false
        let accessibilityContext =
            "\(UsageText.providerName(usage.provider)), \(displayedName(p, fallback: usage))"
        // The second identity line exists only for an email that isn't already the name.
        let email = p?.email.flatMap { $0 == p?.name ? nil : $0 }
        let details = Button(L10n.t(.uiDetails)) { AppDelegate.shared?.showUsageDetail(id: usage.id) }
            .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false, small: true))
            .fixedSize()
            .accessibilityLabel(Text("\(accessibilityContext), \(L10n.t(.uiDetails))"))
            // The note under the provider is outside this row: VoiceOver hears on the row itself
            // why it has no limits and where to change that.
            .accessibilityHint(Text(isUnlinked(usage, p) ? L10n.t(.usageNotLinkedGroup) : ""))
        // An account row says one thing about its sign-in, in a word, and only when there is
        // something to say: in use right now, or sign in again. A saved account that is fine says
        // nothing. The word stands beside the sign-in itself — the email — not beside a name the
        // user gave the account.
        let standing = p?.standing(among: count)
        let badge = standingBadge(standing, for: p)
        // line 1: the name and the plan — both from the current registry
        func nameLine(word: Bool) -> some View {
            HStack(spacing: 6) {
                Text(displayedName(p, fallback: usage))
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(1).truncationMode(.middle)
                // No email line: the name is the sign-in (or all there is), so the word stands here.
                if word { badge }
                if let plan = shortPlan(usage) {
                    Text(plan).font(Theme.small).foregroundStyle(Theme.inkMuted)
                        .lineLimit(1).fixedSize()
                }
            }
        }
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: Theme.gapTight) {
                if let email {
                    // line 1: the name, and Details at its end — every row opens the read-only detail
                    HStack(spacing: 0) { nameLine(word: false); Spacer(minLength: 8); details }
                    // line 2: the masked email and what the row says about it. The line is the
                    // email's own, so the address of the account in use is not cut to make room
                    // for a button, and it reads at full strength.
                    HStack(spacing: 6) {
                        Text(settings.showEmails ? email : Privacy.maskEmails(in: email))
                            .font(Theme.small).foregroundStyle(standing == .inUse ? Theme.ink : Theme.inkMuted)
                            .lineLimit(1).truncationMode(.middle)
                        badge
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, Theme.accountStep)
                } else {
                    // No email to sit next to: the word and Details join the name line.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 0) { nameLine(word: true); Spacer(minLength: 8); details }
                        // Too wide: the word takes the line below, where the other rows have it,
                        // and Details keeps its place at the end of the name line.
                        VStack(alignment: .leading, spacing: Theme.gapTight) {
                            HStack(spacing: 0) { nameLine(word: false); Spacer(minLength: 8); details }
                            badge.padding(.leading, Theme.accountStep)
                        }
                        // Still too wide: Details goes below rather than cut the name — the one
                        // case where a line holds nothing but the button.
                        VStack(alignment: .leading, spacing: Theme.gapTight) {
                            HStack(spacing: 0) { nameLine(word: true); Spacer(minLength: 8) }
                            HStack { Spacer(); details }
                        }
                        // A name too long even for a line of its own is cut either way: Details
                        // stays beside it instead of taking a second line that holds nothing else.
                        HStack(spacing: 0) { nameLine(word: true); Spacer(minLength: 8); details }
                    }
                    // The chosen arrangement moves with its row when the list makes room for the
                    // Guide; without this it is placed afresh and jumps ahead of the row.
                    .geometryGroup()
                }
            }
            // What stands under the account's name — limits, notes, actions — stands a small step in.
            accountDetails(usage, presentation: p, awaiting: awaiting,
                           accessibilityContext: accessibilityContext, now: now)
                .padding(.leading, Theme.accountStep)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(accessibilityContext))
    }

    /// Everything under an account's name line: its limit rows, then what it has to say or offer.
    @ViewBuilder
    private func accountDetails(_ usage: AccountUsage, presentation p: UsageAccountPresentation?,
                                awaiting: Bool, accessibilityContext: String, now: Date) -> some View {
        // "Not linked" is the reason such an account reports nothing. The provider says it once
        // under its accounts (`allUsage`), so the row adds neither it nor the general "not reporting".
        let unlinked = isUnlinked(usage, p)
        let shown = compact ? UsagePresentations.compactWindows(usage, now: now) : usage.windows
        if compact {
            // A model group's name doesn't fit the 84pt name column next to the window kind,
            // so it gets a line of its own over its rows.
            ForEach(MenuLimitGroup.groups(shown, among: usage.windows)) { group in
                VStack(alignment: .leading, spacing: Theme.gapTight) {
                    if let caption = group.caption {
                        Text(caption).font(Theme.small).foregroundStyle(Theme.inkMuted)
                            .lineLimit(1).truncationMode(.tail)
                            .accessibilityAddTraits(.isHeader)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(group.rows) { limitRow(usage, $0.window, now: now) }
                    }
                }
            }
        } else {
            ForEach(UsageRowIdentity.rows(shown, among: usage.windows)) {
                limitRow(usage, $0.window, now: now)
            }
        }
        if let balance = model.apiUsageBalanceHint(for: usage, shownWindows: usage.windows, now: now) {
            Text(L10n.t(.apiBalance, String(format: "$%.2f", balance)))
                .font(Theme.small).foregroundStyle(Theme.inkMuted)
        }
        // A count kept from an earlier read carries its age, like a last-known bar.
        if let resets = UsageText.resetCreditsLine(usage, now: now) {
            Label(resets.text, systemImage: "ticket")
                .font(Theme.small).foregroundStyle(Theme.inkMuted)
                .lineLimit(2)
                .accessibilityLabel(Text(resets.lastKnown
                    ? "\(accessibilityContext), \(L10n.t(.usageLastKnownA11y)), \(resets.text)"
                    : "\(accessibilityContext), \(resets.text)"))
        }
        if compact, usage.windows.count > shown.count {
            Button(L10n.t(.usageMoreLimits, usage.windows.count - shown.count)) {
                AppDelegate.shared?.showUsageDetail(id: usage.id)
            }
            .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false, small: true))
            .accessibilityLabel(Text("\(accessibilityContext), \(L10n.t(.usageMoreLimits, usage.windows.count - shown.count))"))
        }
        if usage.accountRef.hasPrefix("app:"), usage.provider == .claude {
            if awaiting {
                UsageNote(text: L10n.t(.usageRefreshing))
            } else if let reason = UsageText.reason(for: usage), !(unlinked && usage.state == .notReporting) {
                UsageNote(text: reason, tone: isFailure(usage.state) ? .failure : .neutral)
            }
        } else if UsageCollection.canConnect(usage, enabledProviders: settings.enabledUsageProviders) {
            HStack(spacing: 8) {
                Button(L10n.t(.uiConnectUsage)) {
                    SettingsMenu.enableUsageConnection(usage.provider, model: settings, usage: model)
                }
                .buttonStyle(ActionButtonStyle(tint: Theme.quietAccent, prominent: false, small: true))
                .accessibilityLabel(Text("\(accessibilityContext), \(L10n.t(.uiConnectUsage))"))
                // A tool the user doesn't use leaves the list; ⚙︎ › Usage Connections brings it back.
                Button(L10n.t(.uiConnectUsageHide)) {
                    settings.hideUsageConnection(usage.provider)
                    model.applyConsent(settings.enabledUsageProviders,
                                       hidden: settings.hiddenUsageProviders)
                }
                .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false, small: true))
                .accessibilityLabel(Text("\(accessibilityContext), \(L10n.t(.uiConnectUsageHide))"))
            }
        } else if awaiting {
            UsageNote(text: L10n.t(.usageRefreshing))
        } else if let reason = UsageText.reason(for: usage) {
            UsageNote(text: reason, tone: isFailure(usage.state) ? .failure : .neutral)
        }
    }

    /// A saved Claude account with no CLI profile connected: nothing reads its limits.
    private func isUnlinked(_ usage: AccountUsage, _ p: UsageAccountPresentation?) -> Bool {
        p?.environment == .app && UsagePresentations.claudeAppUnlinked(
            usage: usage, boundAccountIDs: Set(model.claudeBindings.map(\.accountId)))
    }

    private func displayedName(_ p: UsageAccountPresentation?, fallback: AccountUsage) -> String {
        let raw = p?.name ?? model.label(of: fallback)
        return !settings.showEmails && raw.contains("@") ? Privacy.maskEmails(in: raw) : raw
    }

    /// What the row says about its sign-in: the same chip, marker and words the Claude and Codex
    /// tabs use for the same fact, so the app has one way of saying it.
    @ViewBuilder
    private func standingBadge(_ standing: UsageAccountPresentation.Standing?,
                               for p: UsageAccountPresentation?) -> some View {
        switch standing {
        case .inUse:
            Chip(text: p?.standingLabel(.inUse, language: L10n.language) ?? L10n.t(.uiStateActive),
                 marker: .current, markerTint: Theme.environmentActive)
                .fixedSize()
        case .needsSignIn:
            // A Codex account signs in again from its own tab, not Claude's.
            Chip(text: L10n.t(.usageLockRequired), marker: .attention)
                .fixedSize()
                .help(p?.usage.provider == .codex ? L10n.t(.usageLockRequiredHelpCodex)
                                                  : L10n.t(.usageLockRequiredHelp, L10n.t(.uiRelogin)))
        case nil:
            EmptyView()
        }
    }

    private func environmentBadge(_ p: UsageAccountPresentation?) -> String? {
        switch p?.environment {
        case .cli: return L10n.t(.usageEnvCLI)
        case .app: return L10n.t(.usageEnvApp)
        case nil: return nil
        }
    }

    private func shortPlan(_ usage: AccountUsage) -> String? {
        UsageText.planTag(apiKey: usage.authentication == .apiKey, plan: usage.plan)
    }

    private func isFailure(_ state: UsageState) -> Bool {
        if case .failed = state { return true }
        return false
    }
}

/// The menu's limit rows under one caption, with ids that stay the same from one reading to the
/// next (`UsageRowIdentity`): a group is the same group when its numbers change.
private struct MenuLimitGroup: Identifiable {
    let id: String
    let caption: String?
    let rows: [UsageRow]

    static func groups(_ shown: [UsageWindow], among windows: [UsageWindow]) -> [MenuLimitGroup] {
        UsageText.menuGroups(shown, among: windows).map { group in
            let rows = UsageRowIdentity.rows(group.windows, among: windows)
            return MenuLimitGroup(id: rows.first?.id ?? "", caption: group.caption, rows: rows)
        }
    }
}

/// One window under an account: name, a remaining-share bar, the remaining %, reset or
/// freshness; pinning stays on the context menu. The bar and its number both show what is
/// LEFT (invalid readings render a dash, never a fake hundred); `usedPercent` stays the
/// JSON/storage meaning everywhere else.
struct UsageBarRow: View {
    let usage: AccountUsage
    let window: UsageWindow
    @ObservedObject var settings: SwitcherModel
    let now: Date
    var compact = false
    /// The detail's own layout: name and remaining share on one line, a full-width bar, then
    /// the full reset sentence — the list's column widths don't apply there.
    var stacked = false
    /// Drain speed for this window, when two readings line up.
    var pace: UsagePace.Reading?
    /// The level this bar showed at the last reading: a level eases only once the remaining share
    /// has clearly recovered (`UsageBarPalette.role`).
    var held: UsageBarPalette.Role?

    /// Remaining 0…100, nil for a reading that isn't a real non-negative number.
    private var left: Int? { UsageText.percentLeft(window.usedPercent) }
    /// How this window renders: current, greyed last-known, or reset-since-read (no number).
    private var display: UsagePresentations.UsageWindowDisplay {
        UsagePresentations.windowDisplay(usage, window, now: now)
    }
    /// Anything that isn't a live current reading renders greyed.
    private var stale: Bool { display != .current }
    /// Pinned for the menu bar title: a pin before the name, and in the spoken summary.
    private var pinned: Bool { settings.usagePins.contains(UsagePriority.key(usage, window)) }
    /// Ample, warning, critical or used up by the number the row shows; stale when it isn't current.
    private var role: UsageBarPalette.Role {
        UsageBarPalette.role(usedPercent: window.usedPercent, warnAt: Double(settings.usageWarnPercent),
                             stale: stale, previous: held)
    }
    private var earlyRunOut: Date? {
        guard !stale, let pace else { return nil }
        return UsagePace.runsOutEarly(pace, window: window)
    }

    /// The compact row shows no remaining share for a stale reading — a dash, never a gauge
    /// number; a reset-passed window drops its number in every mode.
    private var shownLeft: Int? {
        display == .resetSinceRead || (compact && stale) ? nil : left
    }
    /// Estimated run-out in the full localized form, for help and accessibility.
    private var runOutText: String? {
        earlyRunOut.map {
            $0.timeIntervalSince(now) < 60 ? L10n.t(.usageRunsOutSoon)
                : L10n.t(.usageRunsOut, UsageText.countdown(to: $0, from: now))
        }
    }

    /// Reset column text: ALWAYS the real reset time (compact form in the menu, the readable one
    /// in the main window), so the column keeps one width and the bars line up. A stale row
    /// never shows a countdown — a dash here, its age in `note`.
    private var trailingText: String {
        guard !stale, let resetsAt = window.resetsAt else { return "—" }
        return compact ? UsageText.compactCountdown(to: resetsAt, from: now)
                       : UsageText.countdown(to: resetsAt, from: now)
    }

    /// What doesn't fit a fixed column, shown on its own line outside the menu: why a stale
    /// number is stale, or the estimated run-out (the menu keeps that on the marker alone).
    private var note: String? {
        if display == .resetSinceRead { return L10n.t(.usageResetSinceRead) }
        if stale { return UsageText.updatedAgo(readAt: usage.readAt, now: now) }
        return runOutText
    }

    /// The detail's reset line: the full sentence, then the note.
    private var stackedCaption: String? {
        let reset = stale ? nil : window.resetsAt.map {
            $0.timeIntervalSince(now) < 60 ? L10n.t(.usageRefreshingSoon)
                : L10n.t(.usageResetsIn, UsageText.countdown(to: $0, from: now))
        }
        let parts = [reset, note].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The level's glyph and spoken name, so it never rides on color alone; nil when ample or stale.
    private var statusIcon: (name: String, label: String)? {
        guard let name = role.symbol else { return nil }
        switch role {
        case .warning: return (name, L10n.t(.usageWarnA11y))
        case .critical: return (name, L10n.t(.usageCriticalA11y))
        case .exhausted: return (name, L10n.t(.usageExhaustedA11y))
        case .stale, .ample: return nil
        }
    }

    /// Marker before the percentage: the compact stale clock, else the level's glyph, else the
    /// early run-out warning — a state is never told by the bar's color or the note's text alone.
    private var marker: (name: String, tint: Color)? {
        if stale { return compact ? ("clock", Theme.inkMuted) : nil }
        if let statusIcon { return (statusIcon.name, Theme.usageMarker(role)) }
        if earlyRunOut != nil { return ("exclamationmark.triangle.fill", Theme.usageWarn) }
        return nil
    }

    /// Full-length reading for help and VoiceOver: full window name (kind + scope), remaining
    /// share, then either the stale state with its age, or status, the FULL localized reset and
    /// the separately labeled early run-out estimate.
    private var accessibilitySummary: String {
        let value = shownLeft.map { L10n.t(.usageLeft, $0) } ?? "—"
        var parts: [String?] = [UsageText.name(of: window), pinned ? L10n.t(.usagePinnedA11y) : nil, value]
        switch display {
        case .resetSinceRead:
            parts += [L10n.t(.usageResetSinceRead),
                      UsageText.updatedAgo(readAt: usage.readAt, now: now)]
        case .lastKnown where usage.state != .ok:
            parts += [L10n.t(.usageLastKnownA11y),
                      UsageText.updatedAgo(readAt: usage.readAt, now: now),
                      UsageText.reason(for: usage)]
        case .current:
            parts += [statusIcon?.label,
                      window.resetsAt.flatMap { UsageText.resetsInClause($0, now: now) },
                      runOutText,]
            return parts.compactMap { $0 }.joined(separator: ", ")
        default:
            parts += [L10n.t(.usageStaleA11y), UsageText.updatedAgo(readAt: usage.readAt, now: now)]
        }
        return parts.compactMap { $0 }.joined(separator: ", ")
    }

    /// Gemini metric scopes like `gemini-2.5-pro [input]` are unreadably long —
    /// label them `IN <model>`/`OUT <model>` by stripping the exact bracketed
    /// metric suffix and only the leading `gemini-` vendor prefix, preserving all
    /// remaining model/version text. Any other provider/shape uses the full name.
    private var windowLabel: String {
        let fallback = compact
            ? UsageText.compactName(of: window, among: usage.windows)
            : UsageText.name(of: window)
        guard usage.provider == .gemini, let scope = window.scope else { return fallback }
        for (suffix, tag) in [(" [input]", "IN"), (" [output]", "OUT")] where scope.hasSuffix(suffix) {
            var stem = String(scope.dropLast(suffix.count))
            if stem.hasPrefix("gemini-") { stem.removeFirst("gemini-".count) }
            let trimmed = stem.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? fallback : "\(tag) \(trimmed)"
        }
        return fallback
    }

    /// Reading order is the same in every layout: name, bar, marker + remaining share, reset.
    var body: some View {
        Group {
            if stacked { stackedRow } else { listRow }
        }
        .help(accessibilitySummary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .contextMenu {
            let key = UsagePriority.key(usage, window)
            let isPinned = settings.usagePins.contains(key)
            Button(isPinned ? L10n.t(.usageUnpin) : L10n.t(.usagePin)) { AppModel.usage.togglePin(key) }
        }
    }

    /// Width of the name column outside the menu; the note below the row lines up with the bar.
    /// Fits the longest full name seen, "週間 · Claude And Gpt Models" (196pt), without cutting it.
    private static let wideNameWidth: CGFloat = 200
    /// Fits the longest localized countdown ("11日 23時間") without scaling.
    private static let wideResetWidth: CGFloat = 88

    /// One line: name 84 (compact: scope only, else the unscoped kind) · bar ≤88 (flexible in
    /// the main window) · marker + percent 58 · reset 52 (88 in the main window), 8pt gaps; the
    /// compact cells flex so percent and reset sit on the row's right edge. Every column is a
    /// fixed width, so bars and numbers align down the list.
    private var listRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                nameLabel.frame(width: compact ? 84 : Self.wideNameWidth, alignment: .leading)
                bar.frame(maxWidth: compact ? 88 : .infinity)
                if compact { Spacer(minLength: 0) }
                percent.frame(width: 58, alignment: .trailing)
                Text(trailingText).font(Theme.small.monospacedDigit())
                    .foregroundStyle(Theme.inkMuted)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: compact ? 52 : Self.wideResetWidth, alignment: .trailing)
            }
            if !compact, let note {
                Text(note).font(Theme.small).foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, Self.wideNameWidth + 8)
            }
        }
    }

    /// The detail's two-line limit: name and remaining share, a full-width bar, the reset sentence.
    private var stackedRow: some View {
        VStack(alignment: .leading, spacing: Theme.gapTight) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                nameLabel
                Spacer(minLength: 8)
                percent
            }
            bar
            if let stackedCaption {
                Text(stackedCaption).font(Theme.small).foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var nameLabel: some View {
        HStack(spacing: 2) {
            if pinned {
                Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(Theme.inkMuted)
            }
            Text(windowLabel)
                .font(.system(size: 12)).foregroundStyle(stale ? Theme.inkMuted : Theme.ink)
                .lineLimit(1).truncationMode(.tail)
                .minimumScaleFactor(usage.provider == .gemini ? 0.8 : (compact ? 0.85 : 1))
        }
    }

    /// A reading that changes while the row is on screen moves the bar to its new length and
    /// level; a row that appears is drawn where it stands.
    private var bar: some View {
        UsageBar(left: shownLeft, role: role)
            .motion(.value, value: shownLeft)
            .motion(.value, value: role)
    }

    private var percent: some View {
        HStack(spacing: 3) {
            if let marker {
                // The used-up ring is drawn in outline, so it gets the weight the filled glyphs have.
                Image(systemName: marker.name)
                    .font(.system(size: 10, weight: role == .exhausted ? .bold : .regular))
                    .foregroundStyle(marker.tint)
                    .transition(.opacity)
            }
            // A new number is there at once — never rolled or faded through values that were not
            // read. Only a change of the number is exempt: the text still moves with its row.
            Text(shownLeft.map { "\($0)%" } ?? "—")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(stale ? Theme.inkMuted : Theme.ink)
                .animation(nil, value: shownLeft)
        }
        // The level's glyph fades in or out beside the number.
        .motion(.swap, value: marker?.name)
    }
}

/// Refresh button: a system progress indicator while a read is in flight, disabled meanwhile.
private struct UsageRefreshButton: View {
    @ObservedObject var model: UsageModel

    var body: some View {
        Button { model.refresh() } label: {
            // A ProgressView instead of a repeatForever rotation: endless value animations
            // are not reliably cancelled by assigning the model value back.
            ZStack {
                if model.isRefreshing {
                    ProgressView().controlSize(.small).transition(.opacity)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .transition(.opacity)
                }
            }
            .frame(width: 16, height: 16)
            .motion(.swap, value: model.isRefreshing)
        }
        // Disabled only while its own spinner shows, which must not be dimmed.
        .buttonStyle(IconButtonStyle(dimsWhenDisabled: false))
        .keyboardShortcut("r", modifiers: .command)
        .disabled(model.isRefreshing)
        .help(L10n.t(.usageRefreshHelp))
        .accessibilityLabel(L10n.t(.uiRefresh))
    }
}

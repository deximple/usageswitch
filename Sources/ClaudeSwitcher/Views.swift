import SwiftUI
import SwitcherCore

struct AccountRow: View {
    let account: AccountStatus
    let revealed: Bool
    let busy: Bool
    let onSwitch: () -> Void
    let onEnroll: () -> Void
    let onToggleEmail: () -> Void
    var onRename: (() -> Void)? = nil
    var onRemove: (() -> Void)? = nil
    var compact = false
    /// "Always show emails" is on: nothing to toggle.
    var alwaysRevealed = false
    @State private var hovering = false

    /// Named only by an id prefix: the rename button stays visible until it gets a name.
    private var needsName: Bool { SwitcherModel.needsName(account) }

    /// The name hides an email address: clicking it shows or hides it (like the email line).
    private var titleIsMasked: Bool { SwitcherModel.displayLabel(account) != account.label }

    @ViewBuilder
    private func titleView(font: Font) -> some View {
        let text = Text(title).font(font).foregroundStyle(Theme.ink).lineLimit(compact ? 2 : 1).truncationMode(.middle)
        if titleIsMasked && !alwaysRevealed {
            Button(action: onToggleEmail) { text }
                .buttonStyle(.plain)
                .help(revealed ? L10n.t(.uiEmailHide) : L10n.t(.uiEmailShow))
        } else {
            text
        }
    }

    /// Accounts without a custom name are named by their email, so the title follows the email's masking.
    private var title: String { revealed ? account.label : SwitcherModel.displayLabel(account) }

    private var marker: StatusMarker { .claude(account.snapshot, active: account.isActive) }

    /// What the row says about the account, in a word, and only when it differs from the ordinary
    /// (`StatusMarker.isOrdinary`): a saved account that can be switched to says nothing, since
    /// the Switch button already does.
    @ViewBuilder
    private var stateChip: some View {
        if let word = StatusMarker.claudeWord(account.snapshot, active: account.isActive) {
            Chip(text: L10n.t(word), marker: marker).fixedSize()
        }
    }

    /// The email line exists only for an email that isn't already the name.
    private var email: String? { account.email.flatMap { $0 == account.label ? nil : $0 } }

    /// The second line holds the email and what the row says about it, the same order the usage
    /// list uses. With neither there is no second line.
    private var hasSecondLine: Bool { email != nil || !marker.isOrdinary }

    @ViewBuilder
    private func emailView(_ email: String) -> some View {
        // The address of the account in use reads at full strength, as in the usage list.
        let tint = account.isActive ? Theme.ink : Theme.inkMuted
        if alwaysRevealed {
            Text(email).font(Theme.caption).foregroundStyle(tint).lineLimit(1).truncationMode(.middle)
        } else {
            Button(action: onToggleEmail) {
                Text(revealed ? email : Privacy.maskEmail(email))
                    .font(Theme.caption).foregroundStyle(tint).lineLimit(1).truncationMode(.middle)
            }
            .buttonStyle(.plain)
            .help(revealed ? L10n.t(.uiEmailHide) : L10n.t(.uiEmailShow))
            .accessibilityLabel(revealed ? L10n.t(.uiEmailAxRevealed, email) : L10n.t(.uiEmailAxMasked))
        }
    }

    /// The account UUID lives behind Info so the row stays a single title line; the popover
    /// keeps it selectable and never reveals a masked email.
    private var infoButton: some View {
        Button { showInfo.toggle() } label: {
            Image(systemName: "info.circle").font(.system(size: 11)).foregroundStyle(Theme.inkMuted)
        }
        .buttonStyle(IconButtonStyle())
        .accessibilityLabel(L10n.t(.uiAccountDetails))
        .popover(isPresented: $showInfo, arrowEdge: .top) {
            Text(alwaysRevealed ? account.accountUuid : Privacy.maskEmails(in: account.accountUuid))
                .font(Theme.mono).foregroundStyle(Theme.inkMuted)
                .textSelection(.enabled).padding(10)
        }
    }
    @State private var showInfo = false

    /// Shown on hover next to the name, so renaming is discoverable without the context menu.
    @ViewBuilder
    private var renameButton: some View {
        if let onRename {
            Button(action: onRename) {
                Image(systemName: "pencil")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.inkMuted)
            }
            .buttonStyle(IconButtonStyle())
            .disabled(busy)
            .opacity(hovering || needsName ? 1 : 0)
            .help(L10n.t(.uiRename))
            .accessibilityLabel(L10n.t(.uiRename))
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.gapRow) {
            VStack(alignment: .leading, spacing: Theme.gapTight) {
                // line 1: the name, with Info — it tells more about the account, not about the email
                HStack(spacing: 8) {
                    if compact {
                        titleView(font: Theme.rowTitle).fixedSize(horizontal: false, vertical: true)
                    } else {
                        titleView(font: Theme.rowTitle)
                    }
                    // Rename last, so the room it keeps while hidden does not part Info from the name.
                    // The two glyphs stand two reaches apart, so a click between them is the nearer one's.
                    HStack(spacing: IconButtonLook.sideBySideGap) {
                        infoButton
                        if !compact { renameButton }
                    }
                }
                // line 2: the email and what the row says about it
                if hasSecondLine {
                    AccountEmailLine(email: { if let email { emailView(email) } }, word: { stateChip })
                }
            }
            Spacer(minLength: 8)
            // Fixed, so the stack sizes the button first and the name column gets the rest; a
            // button that could shrink would cap that column at half the row.
            trailing.fixedSize()
        }
        .padding(.horizontal, Theme.rowInset(compact: compact))
        .padding(.vertical, compact ? 8 : 12)
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusCard - 4, style: .continuous)
                .fill(account.isActive ? Theme.active.opacity(StatusPalette.currentRowOpacity) : .clear)
                // After a switch the mark of the current row leaves one row and arrives on another.
                .motion(.swap, value: account.isActive))
        .onHover { hovering = $0 }
        .contextMenu {
            if let onRename {
                Button(L10n.t(.uiRename), action: onRename).disabled(busy)
            }
            if !account.isActive {
                Button(L10n.t(.uiReloginMenu), action: onEnroll).disabled(busy)
            }
            if let onRemove, !account.isActive {
                Divider()
                Button(L10n.t(.uiRemoveSaved), role: .destructive, action: onRemove).disabled(busy)
            }
        }
        .padding(.horizontal, -Theme.rowInset(compact: compact))
        .accessibilityElement(children: .contain)
    }

    /// The account in use has nothing to offer here: its row is marked by its background and says
    /// "In use" beside the email. A third mark in the button's place would say it once more.
    @ViewBuilder
    private var trailing: some View {
        if !account.isActive {
            switch account.snapshot {
            case .ready:
                Button(L10n.t(.uiSwitch), action: onSwitch)
                    .buttonStyle(ActionButtonStyle())
                    .disabled(busy)
                    .accessibilityLabel(L10n.t(.uiSwitchAx, SwitcherModel.displayLabel(account)))
                    .help(L10n.t(.uiSwitchHelp))
            case .expired, .corrupt:
                Button(L10n.t(.uiRelogin), action: onEnroll)
                    .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false))
                    .disabled(busy)
                    .accessibilityLabel(L10n.t(.uiEnrollAx, SwitcherModel.displayLabel(account)))
                    .help(L10n.t(.uiEnrollHelp))
            }
        }
    }
}

struct ActiveHeader: View {
    let status: SwitcherStatus
    var revealed = false
    var onToggleEmail: () -> Void = {}
    var compact = false
    var alwaysRevealed = false

    @ViewBuilder
    private func email(_ email: String) -> some View {
        if alwaysRevealed {
            Text(email)
        } else {
            Button(action: onToggleEmail) {
                Text(revealed ? email : Privacy.maskEmail(email))
            }
            .buttonStyle(.plain)
            .help(revealed ? L10n.t(.uiEmailHide) : L10n.t(.uiEmailShow))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 6) {
            Text(L10n.t(.uiHeaderTitle))
                .font(Theme.eyebrow)
                .foregroundStyle(Theme.inkMuted)
            if let active = status.activeAccount {
                Text(status.accounts.filter(\.isActive)
                    .map { revealed ? $0.label : SwitcherModel.displayLabel($0) }.joined(separator: " · "))
                    .font(compact ? .system(size: 16, weight: .semibold) : Theme.display)
                    .foregroundStyle(Theme.current)
                    .lineLimit(1).truncationMode(.middle)
                if let address = active.email {
                    email(address)
                        .font(Theme.body)
                        .foregroundStyle(Theme.ink)
                }
            } else if let address = status.claude.activeEmail {
                email(address)
                    .font(compact ? .system(size: 16, weight: .semibold) : Theme.display)
                    .foregroundStyle(Theme.ink)
            } else if status.claude.activeAccountUuid != nil {
                Text(L10n.t(.uiHeaderNotInList))
                    .font(compact ? .system(size: 16, weight: .semibold) : Theme.display)
                    .foregroundStyle(Theme.ink)
            } else {
                Text(status.claude.running ? L10n.t(.uiHeaderSignedOut) : L10n.t(.uiHeaderClaudeOff))
                    .font(compact ? .system(size: 16, weight: .semibold) : Theme.display)
                    .foregroundStyle(Theme.inkMuted)
            }
            if !compact {
                HStack(spacing: 14) {
                    // The dot carries the color and is filled or hollow; the word stays at body contrast.
                    Label {
                        Text(status.claude.running ? L10n.t(.uiRunning) : L10n.t(.uiOff)).foregroundStyle(Theme.ink)
                    } icon: {
                        Image(systemName: status.claude.running ? "circle.fill" : "circle")
                            .foregroundStyle(status.claude.running ? Theme.ready : Theme.inkMuted)
                    }
                    Label(L10n.t(.uiCodeSessions, status.claude.codeSessions), systemImage: "terminal")
                    if let v = status.claude.version { Label("v\(v)", systemImage: "shippingbox") }
                }
                .font(Theme.caption)
                .foregroundStyle(Theme.inkMuted)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct StepsView: View {
    let steps: [SwitchStep]
    let working: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                let isLast = index == steps.count - 1
                HStack(spacing: 8) {
                    if isLast && working {
                        ProgressView().controlSize(.small).frame(width: 14, height: 14)
                    } else {
                        Image(systemName: step == .rollingBack ? "arrow.uturn.backward.circle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(step == .rollingBack ? Theme.relogin : Theme.ready)
                            .frame(width: 14)
                    }
                    Text(step.title)
                        .font(Theme.caption)
                        .foregroundStyle(isLast && working ? Theme.ink : Theme.inkMuted)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.t(.uiStepsAx, steps.map(\.title).joined(separator: ", ")))
    }
}

/// A switch on one line: while it runs, the step it is at; once it has ended, only the way to its
/// steps. The whole list opens on request — a run has ten steps and a result that says how it
/// ended, and the list is for the time something needs looking into.
struct SwitchProgressView: View {
    let steps: [SwitchStep]
    let working: Bool
    /// The wait for Claude has gone on: the user may end Claude themselves.
    let offersForceQuit: Bool
    let onForceQuit: () -> Void
    @Binding var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if working, let current = steps.last {
                    ProgressView().controlSize(.small).frame(width: 14, height: 14)
                    Text(wrapping: current.title).font(Theme.caption).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if offersForceQuit {
                        // The step's sentence gives way, not the button's name.
                        Button(L10n.t(.uiForceQuit) + "…", action: onForceQuit)
                            .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false, small: true))
                            .fixedSize()
                    }
                }
                disclosure.fixedSize()
                if !working { Spacer(minLength: 0) }
            }
            if expanded {
                StepsView(steps: steps, working: working).transition(.reveal)
            }
        }
    }

    /// One chevron that turns, as the Guide's does.
    private var disclosure: some View {
        Button {
            withAnimation(Motion.animation(expanded ? .dismiss : .reveal, reduceMotion: reduceMotion)) {
                expanded.toggle()
            }
        } label: {
            HStack(spacing: 4) {
                Text(L10n.t(.uiSteps))
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .font(Theme.caption).foregroundStyle(Theme.inkMuted)
            .frame(minHeight: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Named for what it opens, and said to be open or shut, as the Guide's is. The step the
        // run is at is the line beside it; the list reads itself out where it stands.
        .accessibilityValue(expanded ? L10n.t(.usageGuideExpandedA11y) : L10n.t(.usageGuideCollapsedA11y))
    }
}

/// Live card while a "sign in to another account" run is pending: the waiting hint,
/// or the freshly detected sign-in with save / back / dismiss actions.
struct EnrollmentCard: View {
    @ObservedObject var model: SwitcherModel
    let status: SwitcherStatus
    let enrollment: SwitcherModel.EnrollmentContext

    private var previous: AccountStatus? {
        status.accounts.first { $0.id == enrollment.previousAccountID }
    }

    private var detectedName: String {
        if let email = status.claude.activeEmail { return Privacy.maskEmail(email) }
        return String((status.claude.activeAccountUuid ?? "????????").prefix(8))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gapRow) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: enrollment.detectedNewLogin ? "checkmark.seal.fill" : "person.badge.clock")
                    .foregroundStyle(enrollment.detectedNewLogin ? Theme.ready : Theme.alias)
                Text(wrapping: enrollment.detectedNewLogin
                     ? L10n.t(.uiEnrollDetected, detectedName)
                     : L10n.t(.uiEnrollAwaiting))
                    .font(Theme.caption).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                if enrollment.detectedNewLogin {
                    Button(L10n.t(.uiCapture)) { model.saveEnrollmentLogin() }
                        .buttonStyle(ActionButtonStyle(filled: StatusPalette.confirmButton))
                        .disabled(model.isBusy)
                }
                if let previous {
                    Button(L10n.t(.uiEnrollBackTo, SwitcherModel.displayLabel(previous))) {
                        model.restoreEnrollment()
                    }
                    .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false))
                    .disabled(model.isBusy)
                }
                Spacer()
                Button(L10n.t(.uiCancel)) { model.dismissEnrollment() }
                    .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false))
                    .disabled(model.isBusy)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.alias.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.alias.opacity(0.35)))
    }
}

struct BannerView: View {
    let banner: SwitcherModel.Banner
    /// Once per result across every surface showing it (the menu and the window can at the same time).
    @MainActor private static var announcements = AnnouncementGate()

    /// A switch or save takes many seconds: VoiceOver hears how it ended without looking for it.
    /// Standing notices (`.info`) are read where they are, not spoken every time a list appears.
    private func announce() {
        guard banner.kind != .info else { return }
        let text = Privacy.maskEmails(in: banner.text)
        guard Self.announcements.shouldAnnounce(text, at: Date()) else { return }
        AccessibilityNotification.Announcement(text).post()
    }

    var body: some View {
        let color: Color = banner.kind == .error ? Theme.danger : banner.kind == .success ? Theme.ready : Theme.alias
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: banner.kind == .error ? "exclamationmark.triangle.fill" : banner.kind == .success ? "checkmark.seal.fill" : "info.circle.fill")
                .foregroundStyle(color)
            Text(wrapping: Privacy.maskEmails(in: banner.text))
                .font(Theme.caption)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(color.opacity(0.35)))
        .accessibilityElement(children: .combine)
        .onAppear(perform: announce)
        .onChange(of: banner.text) { _, _ in announce() }
    }
}

struct ConfirmationModifier: ViewModifier {
    @ObservedObject var model: SwitcherModel

    func body(content: Content) -> some View {
        content.alert(
            Privacy.maskEmails(in: model.pendingConfirmation?.title ?? ""),
            isPresented: Binding(get: { model.pendingConfirmation != nil }, set: { if !$0 { model.pendingConfirmation = nil } }),
            presenting: model.pendingConfirmation
        ) { action in
            if action.fromURL {
                // Requested from a link: Return/Escape cancel; only an explicit click proceeds.
                Button(L10n.t(.uiContinue)) { model.confirm(action) }
                Button(L10n.t(.uiCancel), role: .cancel) { model.pendingConfirmation = nil }
                    .keyboardShortcut(.defaultAction)
            } else if case .remove = action.kind {
                Button(L10n.t(.uiRemoveSaved), role: .destructive) { model.confirm(action) }
                Button(L10n.t(.uiCancel), role: .cancel) { model.pendingConfirmation = nil }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(action.kind == .enroll ? L10n.t(.uiOpenLogin) : L10n.t(.uiContinue)) { model.confirm(action) }
                    .keyboardShortcut(.defaultAction)
                Button(L10n.t(.uiCancel), role: .cancel) { model.pendingConfirmation = nil }
            }
        } message: { action in
            Text(confirmationText(action))
        }
    }

    private func confirmationText(_ action: SwitcherModel.PendingAction) -> String {
        if case .remove = action.kind { return Privacy.maskEmails(in: action.detail) }
        var parts = action.fromURL ? [L10n.t(.uiConfirmFromURL), L10n.t(.uiConfirmRestart)] : [L10n.t(.uiConfirmRestart)]
        if action.codeSessions > 0 { parts.append(L10n.t(.uiConfirmSessions, action.codeSessions)) }
        if action.kind == .enroll { parts.append(L10n.t(.uiConfirmEnroll)) }
        return parts.joined(separator: "\n\n")
    }
}

struct MainView: View {
    @ObservedObject var model: SwitcherModel
    @ObservedObject var codex: CodexModel
    @ObservedObject var usage: UsageModel
    @ObservedObject var tabs: TabSelection
    /// The steps of a switch are listed on request; a new run starts with them folded.
    @State private var showsSteps = false

    private var providers: Set<UsageProvider> {
        if usage.isDemo { return Set(usage.installations.map { $0.provider }) }
        return TabSelection.providers(installations: usage.installations,
                                      claudeAccounts: model.status?.accounts.count ?? 0,
                                      codexAccounts: codex.status?.accounts ?? [])
    }

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()
            VStack(spacing: 0) {
                TabSwitcher(selection: tabs, visibleProviders: providers)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .trailing) { SettingsMenu(model: model, codex: codex, usage: usage).padding(.trailing, Theme.gapGroup) }
                    .padding(.top, 14)
                    .modifier(NavChrome())
                switch tabs.effectiveTab(providers) {
                case .usage:
                    VStack(spacing: 0) {
                        UsageListHeader(model: usage, settings: model)
                            .frame(maxWidth: 712)
                            .frame(maxWidth: .infinity)
                            .padding([.horizontal, .top], Theme.gapGroup)
                            .padding(.bottom, Theme.gapRow)
                        ScrollView {
                            UsageContent(model: usage, settings: model, codex: codex, tabs: tabs)
                                .frame(maxWidth: 712, alignment: .top)
                                .frame(maxWidth: .infinity)
                                .padding([.horizontal, .bottom], Theme.gapGroup)
                        }
                        // Fixed chrome: a hairline keeps the last row from running into it.
                        Divider()
                        UsageFooter(model: usage)
                            .padding(.horizontal, Theme.gapGroup)
                            .padding(.vertical, Theme.gapRow)
                    }
                case .api:
                    APIContent(usage: usage, settings: model)
                case .claude:
                    if let status = model.status {
                        content(status)
                    } else {
                        ProgressView(L10n.t(.uiLoading)).foregroundStyle(Theme.inkMuted)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                case .codex:
                    CodexMainContent(model: codex, settings: model)
                }
            }
        }
        .frame(minWidth: 660, idealWidth: 700, minHeight: 640, idealHeight: 760)
        .onChange(of: model.isBusy) { _, busy in if busy { showsSteps = false } }
        .modifier(WindowGlassChrome())
        .modifier(ConfirmationModifier(model: model))
        .modifier(RenameModifier(model: model))
        .modifier(CodexAlertsModifier(model: codex))
    }

    /// What stands above the account list: a result, progress, a sign-in that is waiting. When it
    /// comes, grows or goes, the list makes room instead of jumping.
    private struct Notices: Equatable {
        let banner: SwitcherModel.Banner?
        let steps: Int
        let warnings: [String]
        let awaitingLogin: Bool

        var isEmpty: Bool { banner == nil && steps == 0 && warnings.isEmpty && !awaitingLogin }
    }

    private func notices(_ status: SwitcherStatus) -> Notices {
        Notices(banner: model.banner, steps: model.steps.count, warnings: status.warnings,
                awaitingLogin: model.phase == .awaitingLogin && model.enrollment != nil)
    }

    @ViewBuilder
    private func content(_ status: SwitcherStatus) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                ActiveHeader(status: status, revealed: model.isRevealed(SwitcherModel.headerEmailID),
                             onToggleEmail: { model.toggleEmail(SwitcherModel.headerEmailID) }, alwaysRevealed: model.showEmails)
                VStack(alignment: .trailing, spacing: 6) {
                    if model.isDemo { Chip(text: L10n.t(.uiDemo)) }
                    Button { model.refresh() } label: { Label(L10n.t(.uiRefresh), systemImage: "arrow.clockwise") }
                        .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false))
                        .keyboardShortcut("r", modifiers: .command)
                        .disabled(model.isBusy)
                }
            }
            .padding(Theme.gapGroup)
            .background(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous).fill(Theme.surface)
                .shadow(color: .black.opacity(0.06), radius: 14, y: 6))
            .padding([.horizontal, .top], Theme.gapGroup)

            ActionBarLayout {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.gapGroup) {
                        // Results and progress first: with many accounts they would scroll out of view below the list.
                        if !model.steps.isEmpty || model.banner != nil || !status.warnings.isEmpty {
                            VStack(alignment: .leading, spacing: Theme.gapRow) {
                                if let banner = model.banner { BannerView(banner: banner) }
                                ForEach(status.warnings, id: \.self) { BannerView(banner: .init(kind: .info, text: $0)) }
                                if status.journalUnreadable {
                                    Button(L10n.t(.uiSetAsideJournal)) {
                                        let alert = NSAlert()
                                        alert.messageText = L10n.t(.uiSetAsideJournalTitle)
                                        alert.informativeText = L10n.t(.uiSetAsideJournalBody)
                                        alert.alertStyle = .warning
                                        alert.addButton(withTitle: L10n.t(.uiCancel)) // first = default (Cancel)
                                        alert.addButton(withTitle: L10n.t(.uiSetAsideJournal))
                                        if alert.runModal() == .alertSecondButtonReturn {
                                            model.setAsidePendingJournal()
                                        }
                                    }
                                    .font(Theme.caption)
                                }
                                if !model.steps.isEmpty {
                                    SwitchProgressView(steps: model.steps, working: model.isBusy,
                                                       offersForceQuit: model.offersForceQuit,
                                                       onForceQuit: { model.confirmForceQuit() },
                                                       expanded: $showsSteps)
                                }
                            }
                            .transition(.reveal)
                        }
                        if model.phase == .awaitingLogin, let enrollment = model.enrollment {
                            EnrollmentCard(model: model, status: status, enrollment: enrollment)
                                .transition(.reveal)
                        }
                        VStack(alignment: .leading, spacing: Theme.gapRow) {
                            Text(L10n.t(.uiAccounts))
                                .font(Theme.eyebrow)
                                .foregroundStyle(Theme.inkMuted)
                            if status.accounts.isEmpty {
                                Text(L10n.t(.uiNoAccounts))
                                    .font(Theme.body)
                                    .foregroundStyle(Theme.inkMuted)
                                    .padding(.vertical, 8)
                            }
                            ForEach(status.accounts) { account in
                                AccountRow(account: account, revealed: model.isRevealed(account.id), busy: model.isBusy,
                                           onSwitch: { model.requestSwitch(account) }, onEnroll: { model.requestEnroll() },
                                           onToggleEmail: { model.toggleEmail(account.id) },
                                           onRename: { model.requestRename(account) },
                                           onRemove: { model.requestRemove(account) }, alwaysRevealed: model.showEmails)
                            }
                        }
                    }
                    .padding(Theme.gapGroup)
                    .motion(notices(status).isEmpty ? .dismiss : .reveal, value: notices(status))
                }
            } bar: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Button(L10n.t(.uiCapture)) { model.requestCapture() }
                            .buttonStyle(model.phase == .awaitingLogin
                                ? ActionButtonStyle(filled: StatusPalette.confirmButton)
                                : ActionButtonStyle(tint: Theme.ink, prominent: false))
                            .disabled(model.isBusy || !status.claude.running)
                            .help(L10n.t(.uiCaptureHelp))
                        Button(L10n.t(.uiNewLogin)) { model.requestEnroll() }
                            .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false))
                            .disabled(model.isBusy)
                            .help(L10n.t(.uiNewLoginHelp))
                        Spacer()
                        if let backup = status.originalBackup {
                            Text(L10n.t(.uiBackupOK)).font(Theme.caption).foregroundStyle(Theme.inkMuted).help(backup)
                        }
                        if !status.relaunchers.isEmpty {
                            Text(L10n.t(.uiRelaunchers, status.relaunchers.joined(separator: ", ")))
                                .font(Theme.caption).foregroundStyle(Theme.inkMuted)
                                .lineLimit(1).truncationMode(.middle)
                                .help(L10n.t(.uiRelaunchersHelp))
                        }
                    }
                }
            }
        }
    }
}

struct MenuView: View {
    @ObservedObject var model: SwitcherModel
    @ObservedObject var codex: CodexModel
    @ObservedObject var usage: UsageModel
    @ObservedObject var tabs: TabSelection
    /// Measured heights: the scrolling body shares one 600-pt panel budget with the fixed
    /// top (navigation + segment picker) and bottom (usage footer + controls) chrome, so the
    /// complete menu can never push controls off the screen under the pointer.
    @State private var bodyHeight: CGFloat = 120
    @State private var chromeTop: CGFloat = 60
    @State private var chromeHeight: CGFloat = 140
    /// The tabs as the reading guide shows them: all four, Usage chosen, whatever the user has.
    @StateObject private var guideTabs = TabSelection(forced: .usage)
    /// The reading guide's one page stands in place of the menu's content while it is open.
    @State private var showsGuidePage = LaunchOptions.guidePage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The menu panel counts as a visible surface for the status-poll cadence (audit P3).
    private func notePanelVisible(_ visible: Bool) { AppModel.noteSurface(.menuPanel, open: visible) }

    private var panelCap: CGFloat {
        let mouse = NSEvent.mouseLocation
        // `--snapshot-height` lifts the panel budget so README renders can show
        // the full list; the menu keeps its own chrome-aware fitting.
        if let height = LaunchOptions.snapshotHeight { return height }
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let room = (screen?.visibleFrame.height ?? 600) - 80
        // The guide's sample list is shown whole, so a step never points at a row scrolled away.
        return model.readingGuideStep == nil ? min(600, room) : room
    }

    private var providers: Set<UsageProvider> {
        if usage.isDemo { return Set(usage.installations.map { $0.provider }) }
        return TabSelection.providers(installations: usage.installations,
                                      claudeAccounts: model.status?.accounts.count ?? 0,
                                      codexAccounts: codex.status?.accounts ?? [])
    }

    /// Scroll to the account the guide pointed at, once its tab has actually laid out —
    /// the id may not exist in the ScrollView until after the tab switch renders.
    private func scrollToFocus(_ proxy: ScrollViewProxy) {
        guard let id = codex.focusedAccountID, tabs.effectiveTab(providers) == .codex,
              codex.status?.accounts.contains(where: { $0.id == id }) == true else { return }
        let jump = {
            withAnimation(Motion.animation(.value, reduceMotion: reduceMotion)) {
                proxy.scrollTo(id, anchor: .center)
            }
        }
        jump()
        DispatchQueue.main.async { jump() }
    }

    /// The top of the menu's scrolling content.
    private static let listTop = "menu-list-top"

    /// The reading guide's example list, drawn by the user's own warning line.
    private var guideSample: ReadingGuide.Sample {
        ReadingGuide.sample(now: Date(), warnAt: Double(model.usageWarnPercent))
    }

    /// On a screen too short for the whole example list, moves the list to what the step lights.
    /// The list cannot be scrolled by hand while the guide is open.
    private func scrollToGuideSpot(_ proxy: ScrollViewProxy) {
        guard let step = model.readingGuideStep,
              let target = ReadingGuide.scrollTarget(for: step, in: guideSample) else { return }
        let jump = {
            withAnimation(Motion.animation(.value, reduceMotion: reduceMotion)) {
                proxy.scrollTo(target, anchor: .top)
            }
        }
        jump()
        DispatchQueue.main.async { jump() }
    }

    /// The menu's side margin. The scrolling body spans the full width and takes the margin
    /// inside, so the scroller sits in the margin and a row's wash can reach into it.
    private static let inset: CGFloat = UsageGlanceLook.inset

    var body: some View {
        // One container for the panel's two faces: opening or closing the page is not the panel
        // appearing or disappearing.
        ZStack {
            if showsGuidePage {
                ReadingGuidePage(warnAt: Double(model.usageWarnPercent),
                                 onReplay: {
                                     showsGuidePage = false
                                     model.restartReadingGuide()
                                 },
                                 onClose: { showsGuidePage = false })
                    .padding(Self.inset)
                    .frame(width: UsageGlanceLook.menuWidth)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(Theme.canvas)
            } else {
                menu
            }
        }
        .onAppear {
            notePanelVisible(true)
            model.startReadingGuideIfUnseen()
        }
        .onDisappear {
            notePanelVisible(false)
            // The menu opens on its list the next time, not on a page that was left open.
            showsGuidePage = false
        }
    }

    private var menu: some View {
        // The reading guide runs over a sample list, on the Usage tab, whatever is in the user's own.
        let guide = model.readingGuideStep.map { (step: $0, sample: guideSample) }
        let tab = guide == nil ? tabs.effectiveTab(providers) : .usage
        return VStack(alignment: .leading, spacing: Theme.gapRow) {
            VStack(alignment: .leading, spacing: Theme.gapRow) {
                TabSwitcher(selection: guide == nil ? tabs : guideTabs,
                            visibleProviders: guide == nil ? providers : [.claude, .codex])
                    .guideSpot(.tabs)
                    .frame(maxWidth: .infinity)
                if tab == .usage {
                    UsageListHeader(model: usage, settings: model, compact: true, sample: guide != nil)
                }
            }
            .padding(.horizontal, Self.inset)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { chromeTop = $0 }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.gapRow) {
                        if let guide {
                            // A picture to point at, not a list to use: the guide's bubble speaks for it.
                            UsageGlanceList(glance: guide.sample.glance, model: usage, settings: model,
                                            tabs: tabs, isExample: true)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        } else {
                            switch tab {
                            case .usage: UsageContent(model: usage, settings: model, codex: codex, tabs: tabs, compact: true)
                            case .api: APIContent(usage: usage, settings: model, compact: true)
                            case .claude: claudeContent
                            case .codex: CodexMenuContent(model: codex, settings: model)
                            }
                        }
                    }
                    .id(Self.listTop)
                    .padding(.horizontal, Self.inset)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { bodyHeight = $0 }
                }
                // -48: the outer vertical padding (14) and the two inter-section spacings aren't measured.
                .frame(height: max(0, min(bodyHeight, panelCap - chromeTop - chromeHeight - 48)))
                .scrollIndicators(.automatic)
                .onAppear { scrollToFocus(proxy) }
                .onChange(of: codex.focusedAccountID) { _, _ in scrollToFocus(proxy) }
                .onChange(of: tabs.tab) { _, _ in scrollToFocus(proxy) }
                .onChange(of: model.readingGuideStep, initial: true) { before, step in
                    if step != nil {
                        scrollToGuideSpot(proxy)
                    } else if before != nil {
                        // The user's own list stands at its top when the guide leaves.
                        proxy.scrollTo(Self.listTop, anchor: .top)
                    }
                }
            }
            VStack(alignment: .leading, spacing: Theme.gapRow) {
                if tab == .usage {
                    UsageFooter(model: usage, compact: true,
                                showsInUseLegend: guide?.sample.glance.showsInUseLegend
                                    ?? UsageGlance.showsInUseLegend(
                                        for: usage.board(claude: model.status, codex: codex.status, now: Date())))
                }
                Divider()
                HStack {
                    Button(L10n.t(.uiOpenWindow)) { AppDelegate.shared?.showMainWindow() }
                        .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false))
                    Spacer()
                    // The Guide belongs to the usage list; its control stands with the menu's others.
                    if tab == .usage {
                        UsageGuideButton(model: usage, settings: model)
                    }
                    SettingsMenu(model: model, codex: codex, usage: usage,
                                 onReadingGuide: { showsGuidePage = true })
                    Button(L10n.t(.uiQuit)) { NSApp.terminate(nil) }
                        .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false))
                        .keyboardShortcut("q")
                        .disabled(model.isBusy)
                        .help(model.isBusy ? L10n.t(.uiQuitHelpBusy) : L10n.t(.uiQuitHelp, ProductInfo.name))
                }
            }
            .padding(.horizontal, Self.inset)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { chromeHeight = $0 }
        }
        .padding(.vertical, Self.inset)
        .frame(width: UsageGlanceLook.menuWidth)
        .background(Theme.canvas)
        // Over everything, the menu's own controls included: while the guide is open it is the
        // only thing to act on — for VoiceOver too, which would otherwise still reach the
        // buttons under the cover.
        .accessibilityHidden(guide != nil)
        .overlayPreferenceValue(GuideSpotKey.self) { anchors in
            if let guide {
                GeometryReader { proxy in
                    ReadingGuideOverlay(
                        step: guide.step,
                        spots: ReadingGuide.spots(for: guide.step, in: guide.sample)
                            .compactMap { anchors[$0].map { proxy[$0] } },
                        warnAt: Double(model.usageWarnPercent),
                        onNext: {
                            // "Show my limits" shows them, whatever tab the guide was started from.
                            if guide.step.isLast { tabs.tab = .usage }
                            model.advanceReadingGuide()
                        },
                        onBack: { model.stepBackInReadingGuide() },
                        onSkip: { model.endReadingGuide() })
                }
            }
        }
        .modifier(ConfirmationModifier(model: model))
        .modifier(RenameModifier(model: model))
        .modifier(CodexAlertsModifier(model: codex))
    }

    @ViewBuilder
    private var claudeContent: some View {
            if let status = model.status {
                ActiveHeader(status: status, revealed: model.isRevealed(SwitcherModel.headerEmailID),
                             onToggleEmail: { model.toggleEmail(SwitcherModel.headerEmailID) }, compact: true,
                             alwaysRevealed: model.showEmails)
                    .padding(.bottom, 4)
                if status.accounts.isEmpty {
                    Text(L10n.t(.uiNoAccounts)).font(Theme.caption).foregroundStyle(Theme.inkMuted)
                }
                ForEach(status.accounts) { account in
                    AccountRow(account: account, revealed: model.isRevealed(account.id), busy: model.isBusy,
                               onSwitch: { model.requestSwitch(account) }, onEnroll: { model.requestEnroll() },
                               onToggleEmail: { model.toggleEmail(account.id) },
                               onRename: { model.requestRename(account) },
                               onRemove: { model.requestRemove(account) }, compact: true, alwaysRevealed: model.showEmails)
                }
                if !model.steps.isEmpty && model.isBusy, let last = model.steps.last {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(last.title).font(Theme.caption).foregroundStyle(Theme.ink)
                    }
                    if model.offersForceQuit {
                        Button(L10n.t(.uiForceQuit) + "…") { model.confirmForceQuit() }
                            .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false, small: true))
                    }
                }
                if let banner = model.banner { BannerView(banner: banner) }
            } else {
                ProgressView()
            }
    }
}

/// Name editor: empty means "use the default name" (shown in the message and as the field's placeholder).
struct RenameModifier: ViewModifier {
    @ObservedObject var model: SwitcherModel

    func body(content: Content) -> some View {
        content
            .alert(
                L10n.t(.uiRenameTitle),
                isPresented: Binding(get: { model.renaming != nil }, set: { if !$0 { model.renaming = nil } }),
                presenting: model.renaming
            ) { account in
                TextField(Privacy.maskEmails(in: account.defaultName), text: $model.renameDraft)
                Button(L10n.t(.uiSave)) { model.rename(account, to: model.renameDraft) }
                    .keyboardShortcut(.defaultAction)
                Button(L10n.t(.uiCancel), role: .cancel) { model.renaming = nil }
            } message: { account in
                Text(L10n.t(.uiRenameMessage, Privacy.maskEmails(in: account.defaultName)))
            }
    }
}


/// Restrained chrome for the main navigation strip only: native glass on macOS 26+ unless the
/// user asked for reduced transparency, a material rounded rect everywhere else. Rows, bars and
/// cards deliberately stay un-glassed.
private struct NavChrome: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.canvas))
        } else if #available(macOS 26.0, *) {
            content
                .padding(6)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            content
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.regularMaterial))
        }
    }
}

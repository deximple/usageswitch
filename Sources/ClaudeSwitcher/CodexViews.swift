import SwiftUI
import SwitcherCore

// MARK: - Tabs

enum AppTab: String, CaseIterable {
    case usage, api, claude, codex
}

/// The selected tab, shared by the window and the menu. Remembered between launches, except for demo screens.
@MainActor
final class TabSelection: ObservableObject {
    /// The key changed for 2.0: the remembered tab moves to Usage for everyone on first launch.
    static let defaultsKey = "selectedTab.v2"
    private let remembers: Bool

    @Published var tab: AppTab {
        didSet { if remembers { UserDefaults.standard.set(tab.rawValue, forKey: Self.defaultsKey) } }
    }

    private let forced: AppTab?

    init(forced: AppTab? = nil) {
        self.forced = forced
        remembers = forced == nil
        tab = forced ?? AppTab(rawValue: UserDefaults.standard.string(forKey: Self.defaultsKey) ?? "") ?? .usage
    }

    /// Usage and API are always available; Claude and Codex appear when present.
    func visibleTabs(_ providers: Set<UsageProvider>) -> [AppTab] {
        var tabs: [AppTab] = [.usage, .api]
        if providers.contains(.claude) || forced == .claude { tabs.append(.claude) }
        if providers.contains(.codex) || forced == .codex { tabs.append(.codex) }
        return tabs
    }

    /// The tab to show: the selection, or Usage when it has no tab. The selection itself is left
    /// alone so a not-yet-loaded inventory never overwrites the remembered tab.
    func effectiveTab(_ providers: Set<UsageProvider>) -> AppTab {
        visibleTabs(providers).contains(tab) ? tab : .usage
    }

    /// Claude when installed or when it has accounts; Codex when installed or when it has a
    /// non-default home. Never Cursor — it has no management tab.
    static func providers(installations: [UsageInstallation], claudeAccounts: Int,
                          codexAccounts: [CodexAccount]) -> Set<UsageProvider> {
        var providers = Set(installations.map(\.provider)).subtracting([.cursor])
        if claudeAccounts > 0 { providers.insert(.claude) }
        // A phantom default home (standard, no identity) must not conjure a Codex tab.
        if codexAccounts.contains(where: { $0.kind != .standard || $0.identity != nil }) {
            providers.insert(.codex)
        }
        return providers
    }
}

struct TabSwitcher: View {
    @ObservedObject var selection: TabSelection
    let visibleProviders: Set<UsageProvider>

    var body: some View {
        let tabs = selection.visibleTabs(visibleProviders)
        if tabs.count == 1 {
            Text(L10n.t(.tabUsage)).font(.headline)
        } else {
            Picker(selection: Binding(get: { selection.effectiveTab(visibleProviders) },
                                      set: { selection.tab = $0 })) {
                ForEach(tabs, id: \.self) { tab in
                    Text(label(of: tab)).tag(tab)
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }

    private func label(of tab: AppTab) -> String {
        switch tab {
        case .usage: return L10n.t(.tabUsage)
        case .api: return L10n.t(.tabAPI)
        case .claude: return L10n.t(.tabClaude)
        case .codex: return L10n.t(.tabCodex)
        }
    }
}

// MARK: - Rows

struct CodexRow: View {
    let account: CodexAccount
    let revealed: Bool
    let busy: Bool
    let onOpen: () -> Void
    let onSignIn: () -> Void
    let onToggleEmail: () -> Void
    let onRename: () -> Void
    let onCopyCommand: () -> Void
    let onReveal: () -> Void
    var onRemove: (() -> Void)? = nil
    var compact = false
    /// "Always show emails" is on: nothing to toggle.
    var alwaysRevealed = false
    /// Set when the guide pointed at this account — a subtle highlight only, no action.
    var focused = false
    @State private var hovering = false

    private var title: String { revealed ? account.label : SwitcherModel.displayName(account.label) }
    private var titleIsMasked: Bool { SwitcherModel.displayName(account.label) != account.label }
    /// A running account, or the one the Guide pointed at.
    private var highlighted: Bool { account.state == .running || focused }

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

    /// The home path lives behind Info so the title stays uncluttered — selectable in
    /// the popover, and opening it never reveals a masked email.
    @State private var showInfo = false

    private var infoButton: some View {
        Button { showInfo.toggle() } label: {
            Image(systemName: "info.circle").font(.system(size: 11)).foregroundStyle(Theme.inkMuted)
        }
        .buttonStyle(IconButtonStyle())
        .accessibilityLabel(L10n.t(.uiAccountDetails))
        .popover(isPresented: $showInfo, arrowEdge: .top) {
            Text(alwaysRevealed ? account.homePath : Privacy.maskEmails(in: account.homePath))
                .font(Theme.mono).foregroundStyle(Theme.inkMuted)
                .textSelection(.enabled).padding(10)
        }
    }

    private var marker: StatusMarker { .codex(account.state) }

    /// What the row says about the account, in a word, and only when it differs from the ordinary
    /// (`StatusMarker.isOrdinary`): a signed-in account says nothing, since Open already does.
    @ViewBuilder
    private var stateChip: some View {
        if let word = StatusMarker.codexWord(account.state) {
            Chip(text: L10n.t(word), marker: marker).fixedSize()
        }
    }

    /// The word beside the name, as the usage list writes it: the plan, or "API" for an API key.
    private var planTag: String? {
        UsageText.planTag(apiKey: account.identity?.mode == .apiKey,
                          plan: account.identity?.mode == .chatgpt ? account.identity?.plan : nil)
    }

    @ViewBuilder
    private var planView: some View {
        if let planTag {
            let tag = Text(planTag).font(Theme.small).foregroundStyle(Theme.inkMuted).lineLimit(1).fixedSize()
            if account.identity?.mode == .apiKey {
                // What "API" means for the bill is one pointer away, not a line on every such row.
                tag.help(L10n.t(.usageAuthApi))
            } else {
                tag
            }
        }
    }

    /// The email line exists only for an email that isn't already the name.
    private var email: String? { account.email.flatMap { $0 == account.label ? nil : $0 } }

    /// The second line holds the email and what the row says about it, the same order the usage
    /// list uses. With neither there is no second line.
    private var hasSecondLine: Bool { email != nil || !marker.isOrdinary }

    @ViewBuilder
    private func emailView(_ email: String) -> some View {
        // The address of a running account reads at full strength, as in the usage list.
        let tint = account.state == .running ? Theme.ink : Theme.inkMuted
        if alwaysRevealed {
            Text(email).font(Theme.caption).foregroundStyle(tint).lineLimit(1).truncationMode(.middle)
        } else {
            Button(action: onToggleEmail) {
                Text(revealed ? email : Privacy.maskEmail(email))
                    .font(Theme.caption).foregroundStyle(tint).lineLimit(1).truncationMode(.middle)
            }
            .buttonStyle(.plain)
            .help(revealed ? L10n.t(.uiEmailHide) : L10n.t(.uiEmailShow))
            // As the Claude row reads it: a masked address is not spelled out dot by dot.
            .accessibilityLabel(revealed ? L10n.t(.uiEmailAxRevealed, email) : L10n.t(.uiEmailAxMasked))
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.gapRow) {
            VStack(alignment: .leading, spacing: Theme.gapTight) {
                // line 1: the name and the plan
                HStack(spacing: 8) {
                    if compact {
                        titleView(font: Theme.rowTitle).fixedSize(horizontal: false, vertical: true)
                    } else {
                        titleView(font: Theme.rowTitle)
                    }
                    planView
                    // Rename last, so the room it keeps while hidden does not part Info from the name.
                    // The two glyphs stand two reaches apart, so a click between them is the nearer one's.
                    HStack(spacing: IconButtonLook.sideBySideGap) {
                        infoButton
                        if !compact {
                            Button(action: onRename) {
                                Image(systemName: "pencil").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.inkMuted)
                            }
                            .buttonStyle(IconButtonStyle())
                            .disabled(busy)
                            .opacity(hovering ? 1 : 0)
                            .help(L10n.t(.uiRename))
                            .accessibilityLabel(L10n.t(.uiRename))
                        }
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
                .fill(highlighted ? Theme.active.opacity(StatusPalette.currentRowOpacity) : .clear)
                .motion(.swap, value: highlighted))
        .onHover { hovering = $0 }
        .contextMenu {
            Button(L10n.t(.uiRename), action: onRename).disabled(busy)
            Button(L10n.t(.codexReauth), action: onSignIn).disabled(busy)
            Divider()
            Button(L10n.t(.codexCopyCommand), action: onCopyCommand)
            Button(L10n.t(.codexRevealInFinder), action: onReveal)
            if let onRemove {
                Divider()
                Button(account.kind == .managed ? L10n.t(.codexRemove) : L10n.t(.codexHide), role: .destructive, action: onRemove)
                    .disabled(busy)
            }
        }
        .padding(.horizontal, -Theme.rowInset(compact: compact))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var trailing: some View {
        switch account.state {
        case .running:
            Button(L10n.t(.codexShow), action: onOpen)
                .buttonStyle(ActionButtonStyle(tint: Theme.quietAccent, prominent: false))
                .disabled(busy)
                .help(L10n.t(.codexOpenHelp))
        case .signedIn:
            Button(L10n.t(.codexOpen), action: onOpen)
                .buttonStyle(ActionButtonStyle())
                .disabled(busy)
                .help(L10n.t(.codexOpenHelp))
        case .signedOut:
            Button(L10n.t(.codexSignIn), action: onSignIn)
                .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false))
                .disabled(busy)
        }
    }
}

extension CodexRow {
    init(account: CodexAccount, model: CodexModel, alwaysReveal: Bool, compact: Bool = false,
         focused: Bool = false) {
        self.init(account: account, revealed: alwaysReveal || model.revealedEmails.contains(account.id), busy: model.isBusy,
                  onOpen: { model.open(account) }, onSignIn: { model.requestReauth(account) },
                  onToggleEmail: { model.toggleEmail(account.id) }, onRename: { model.requestRename(account) },
                  onCopyCommand: { model.copyCommand(account) }, onReveal: { model.revealInFinder(account) },
                  onRemove: account.kind == .standard ? nil : { model.requestRemove(account) }, compact: compact,
                  alwaysRevealed: alwaysReveal, focused: focused)
    }
}

/// A Codex home found on this Mac that isn't in the list: it can be added or hidden, never opened from here.
struct CodexFoundRow: View {
    let found: CodexAccount
    @ObservedObject var model: CodexModel
    var alwaysRevealed = false

    var body: some View {
        HStack(spacing: Theme.gapRow) {
            VStack(alignment: .leading, spacing: Theme.gapTight) {
                Text(alwaysRevealed ? found.label : SwitcherModel.displayName(found.label))
                    .font(Theme.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(1).truncationMode(.middle)
                Text(found.homePath).font(Theme.mono).foregroundStyle(Theme.inkMuted.opacity(0.8)).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(L10n.t(.codexDismiss)) { model.dismiss(found) }
                .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false))
                .disabled(model.isBusy)
            Button(L10n.t(.codexAdopt)) { model.requestAdopt(found) }
                .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false))
                .disabled(model.isBusy)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: Theme.radiusCard - 4, style: .continuous)
            .strokeBorder(Theme.hairline, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }
}

// MARK: - Header and progress

struct CodexHeader: View {
    let status: CodexStatus
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 6) {
            Text(L10n.t(.codexHeaderTitle)).font(Theme.eyebrow).foregroundStyle(Theme.inkMuted)
            if status.installed {
                Text(L10n.t(.codexRunningCount, status.runningCount))
                    .font(compact ? .system(size: 16, weight: .semibold) : Theme.display)
                    .foregroundStyle(status.runningCount > 0 ? Theme.current : Theme.ink)
                if !compact, let version = status.version {
                    Label("Codex v\(version)", systemImage: "shippingbox").font(Theme.caption).foregroundStyle(Theme.inkMuted)
                }
            } else {
                Text(L10n.t(.errCodexNotInstalled)).font(Theme.body).foregroundStyle(Theme.inkMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CodexSignInProgress: View {
    @ObservedObject var model: CodexModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { label; Spacer(minLength: 8); buttons }
            VStack(alignment: .leading, spacing: 8) { label; HStack(spacing: 8) { buttons } }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.alias.opacity(0.09)))
    }

    private var label: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(L10n.t(.codexSigningIn)).font(Theme.body).foregroundStyle(Theme.ink)
        }
    }

    @ViewBuilder
    private var buttons: some View {
        if model.signInLink != nil {
            Button(L10n.t(.codexOpenLinkAgain)) { model.openSignInLink() }
                .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false))
        }
        Button(L10n.t(.uiCancel)) { model.cancelSignIn() }
            .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false))
    }
}

// MARK: - Window and menu content

struct CodexMainContent: View {
    @ObservedObject var model: CodexModel
    @ObservedObject var settings: SwitcherModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Scrolls to the account the guide pointed at — only when it still exists in the list.
    private func scrollToFocus(_ proxy: ScrollViewProxy) {
        guard let id = model.focusedAccountID,
              model.status?.accounts.contains(where: { $0.id == id }) == true else { return }
        let jump = {
            withAnimation(Motion.animation(.value, reduceMotion: reduceMotion)) {
                proxy.scrollTo(id, anchor: .center)
            }
        }
        jump()
        DispatchQueue.main.async { jump() }
    }

    private var signingIn: Bool {
        if case .signingIn = model.phase { return true }
        return false
    }

    /// What stands above the account list; when it comes or goes, the list makes room.
    private struct Notices: Equatable {
        let banner: SwitcherModel.Banner?
        let signingIn: Bool
        let registryUnreadable: Bool

        var isEmpty: Bool { banner == nil && !signingIn && !registryUnreadable }
    }

    private func notices(_ status: CodexStatus) -> Notices {
        Notices(banner: model.banner, signingIn: signingIn, registryUnreadable: status.registryUnreadable)
    }

    var body: some View {
        if let status = model.status {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    CodexHeader(status: status)
                    VStack(alignment: .trailing, spacing: 6) {
                        if model.isDemo { Chip(text: L10n.t(.uiDemo)) }
                        Button { model.refresh() } label: { Label(L10n.t(.uiRefresh), systemImage: "arrow.clockwise") }
                            .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false))
                            .keyboardShortcut("r", modifiers: .command)
                            .disabled(model.isBusy)
                    }
                }
                .padding(Theme.gapGroup)
                .background(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous).fill(Theme.surface))
                .padding([.horizontal, .top], Theme.gapGroup)

                ActionBarLayout {
                    ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: Theme.gapGroup) {
                            if signingIn { CodexSignInProgress(model: model).transition(.reveal) }
                            if let banner = model.banner { BannerView(banner: banner).transition(.reveal) }
                            if status.registryUnreadable {
                                BannerView(banner: SwitcherModel.Banner(kind: .error, text: L10n.t(.codexRegistryUnreadable)))
                                    .transition(.reveal)
                            }
                            VStack(alignment: .leading, spacing: Theme.gapRow) {
                                Text(L10n.t(.uiAccounts)).font(Theme.eyebrow).foregroundStyle(Theme.inkMuted)
                                ForEach(status.accounts) { account in
                                    CodexRow(account: account, model: model, alwaysReveal: settings.showEmails,
                                             focused: model.focusedAccountID == account.id)
                                        .id(account.id)
                                }
                            }
                            if !status.found.isEmpty {
                                VStack(alignment: .leading, spacing: Theme.gapRow) {
                                    Text(L10n.t(.codexFoundTitle)).font(Theme.eyebrow).foregroundStyle(Theme.inkMuted)
                                    Text(L10n.t(.codexFoundHint)).font(Theme.caption).foregroundStyle(Theme.inkMuted)
                                    ForEach(status.found) { found in
                                        CodexFoundRow(found: found, model: model, alwaysRevealed: settings.showEmails)
                                    }
                                }
                            }
                        }
                        .padding(Theme.gapGroup)
                        // A result or a running sign-in arrives above the list, and the list makes room.
                        .motion(notices(status).isEmpty ? .dismiss : .reveal, value: notices(status))
                    }
                    .onAppear { scrollToFocus(proxy) }
                    .onChange(of: model.focusedAccountID) { _, _ in scrollToFocus(proxy) }
                    }
                } bar: {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Button(L10n.t(.codexAdd)) { model.add() }
                                .buttonStyle(ActionButtonStyle(filled: StatusPalette.neutralButton))
                                .disabled(model.isBusy || !status.installed)
                                .help(L10n.t(.codexAddHelp))
                            Spacer()
                        }
                    }
                }
            }
        } else {
            ProgressView(L10n.t(.uiLoading)).foregroundStyle(Theme.inkMuted).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct CodexMenuContent: View {
    @ObservedObject var model: CodexModel
    @ObservedObject var settings: SwitcherModel

    var body: some View {
        if let status = model.status {
            CodexHeader(status: status, compact: true).padding(.bottom, 4)
            ForEach(status.accounts) { account in
                CodexRow(account: account, model: model, alwaysReveal: settings.showEmails, compact: true,
                            focused: model.focusedAccountID == account.id)
                    .id(account.id)
            }
            if case .signingIn = model.phase { CodexSignInProgress(model: model) }
            if let banner = model.banner { BannerView(banner: banner) }
            let add = Button(L10n.t(.codexAdd)) { model.add() }
                .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false))
                .disabled(model.isBusy || !status.installed)
                .help(L10n.t(.codexAddHelp))
            if status.found.isEmpty {
                add
            } else {
                // Adding a found home needs the explanation in the window.
                let found = Button(L10n.t(.codexFoundCount, status.found.count)) {
                    AppDelegate.shared?.showMainWindow()
                }
                .buttonStyle(ActionButtonStyle(tint: Theme.quietMuted, prominent: false))
                // Side by side when both labels fit on one line; stacked when they don't
                // (ja, es), so a label never wraps inside its button.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { add; found }
                    VStack(alignment: .leading, spacing: 8) { add; found }
                }
            }
        } else {
            ProgressView()
        }
    }
}

// MARK: - Dialogs

struct CodexAlertsModifier: ViewModifier {
    @ObservedObject var model: CodexModel

    func body(content: Content) -> some View {
        content
            .alert(
                Privacy.maskEmails(in: model.pending?.title ?? ""),
                isPresented: Binding(get: { model.pending != nil }, set: { if !$0 { model.pending = nil } }),
                presenting: model.pending
            ) { action in
                switch action.kind {
                case .adopt: Button(L10n.t(.codexAdopt)) { model.confirm(action) }
                case .remove: Button(L10n.t(.codexRemoveButton), role: .destructive) { model.confirm(action) }
                case .hide: Button(L10n.t(.codexHideButton), role: .destructive) { model.confirm(action) }
                case .reauth: Button(L10n.t(.codexReauthButton)) { model.confirm(action) }
                }
                Button(L10n.t(.uiCancel), role: .cancel) { model.pending = nil }
                    .keyboardShortcut(.defaultAction)
            } message: { action in
                Text(Privacy.maskEmails(in: action.detail))
            }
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

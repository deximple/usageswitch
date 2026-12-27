import AppKit
import SwiftUI
import SwitcherCore

/// Read-only usage detail for one presentation id: full quota bars/resets,
/// honest state/source/version, API billing note, name editing for claude/codex
/// owners. Resolves the CURRENT presentation on every render — a removed account
/// shows unavailable, never a dangling editable row.
struct UsageDetailView: View {
    @ObservedObject var model: SwitcherModel
    @ObservedObject var usage: UsageModel
    @ObservedObject var codex: CodexModel
    let id: String
    let onClose: () -> Void
    @State private var draft: UsageNameDraft?
    @State private var editing = false
    @State private var saveError: String?
    @State private var busy = false

    private func resolve(now: Date) -> (presentation: UsageAccountPresentation, unlinked: Bool)? {
        guard let presentation = usage.presentations(claude: model.status, codex: codex.status, now: now)
            .first(where: { $0.isRow(of: id) }) else { return nil }
        let unlinked = usage.board(claude: model.status, codex: codex.status, now: now)
            .providers.flatMap(\.accounts).first { $0.id == presentation.id }?.unlinked ?? false
        return (presentation, unlinked)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            let resolved = resolve(now: now)
            let current = resolved?.presentation
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let resolved { content(for: resolved.presentation, unlinked: resolved.unlinked, now: now) }
                        else {
                            Text(L10n.t(.usageUnavailable)).font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(16)
                }
                Divider()
                HStack {
                    if editing, let d = draft, let owner = current?.owner {
                        Button(L10n.t(.usageDefaultName)) { draft?.restoreDefault() }
                            .disabled(busy || !d.canRestore)
                        Spacer()
                        Button(L10n.t(.uiCancel)) {
                            editing = false; draft = nil; saveError = nil
                        }.disabled(busy).keyboardShortcut(.cancelAction)
                        Button(L10n.t(.uiSave)) { save(owner, d) }
                            .disabled(busy || model.isBusy || codex.isBusy || !d.canSave)
                            .keyboardShortcut(.defaultAction)
                    } else {
                        Spacer()
                        Button(L10n.t(.uiClose)) { onClose() }
                            .keyboardShortcut(.cancelAction)
                    }
                }
                .padding(10)
            }
            .frame(minWidth: 460, minHeight: 360)
        }
    }

    @ViewBuilder private func content(for p: UsageAccountPresentation, unlinked: Bool, now: Date) -> some View {
        // Which provider this is: two accounts can share a name across providers.
        VStack(alignment: .leading, spacing: Theme.gapTight) {
            HStack(spacing: 6) {
                ProviderIcon(provider: p.usage.provider, size: 16)
                Text(providerLine(p)).font(Theme.eyebrow).foregroundStyle(Theme.inkMuted)
            }
            .accessibilityElement(children: .combine)
            Text(displayedName(p)).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.ink)
            if let email = p.email, email != p.name {
                Text(model.showEmails ? email : Privacy.maskEmails(in: email))
                    .font(.system(size: 12)).foregroundStyle(Theme.inkMuted)
            }
        }
        // A saved Claude account, whichever reading stands for it (its own, or the default CLI's).
        let savedApp = savedClaudeAccountID(p) != nil
        if savedApp {
            if !model.isDemo, let accountID = savedClaudeAccountID(p),
               let account = model.status?.accounts.first(where: { $0.id == accountID }) {
                if let binding = model.claudeUsageProfiles.first(where: { $0.accountId == account.id }) {
                    Text(L10n.t(.uiClaudeProfilePath,
                                NSString(string: binding.profilePath).abbreviatingWithTildeInPath))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Button(L10n.t(.uiClaudeProfileDisconnect)) { disconnectProfile(account.id) }
                        .font(.system(size: 12)).foregroundStyle(Theme.quietAccent)
                    if p.usage.state == .unavailable(.noSignIn) {
                        UsageSignInRemedyView(remedy: .claudeProfile(path: binding.profilePath),
                                              provider: p.usage.provider, subject: displayedName(p), usage: usage)
                    }
                } else {
                    if unlinked {
                        Text(L10n.t(.usageNotLinked)).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Button(L10n.t(.uiClaudeProfileConnect)) { connectProfile(for: account) }
                        .font(.system(size: 12)).foregroundStyle(Theme.quietAccent)
                        .accessibilityLabel(Text("\(displayedName(p)), \(L10n.t(.uiClaudeProfileConnect))"))
                }
            } else if unlinked {
                Text(L10n.t(.usageNotLinked)).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            // The step above has said why and what to do; the list's sentence would say it again
            // and send the reader to the page they are on. An unlinked placeholder row has no
            // reading of its own — "Not linked to CLI quota" above is its reason.
            if !(unlinked && p.usage.state == .notReporting),
               !showsProfileRemedy(p), let reason = UsageText.reason(for: p.usage, now: now) {
                reasonLine(reason, for: p.usage, now: now)
            }
        } else if UsageCollection.canConnect(p.usage, enabledProviders: model.enabledUsageProviders) {
            Text(L10n.t(.usageConnectionHelp)).font(.system(size: 11))
                .foregroundStyle(.secondary)
            Button(L10n.t(.uiConnectUsage)) {
                SettingsMenu.enableUsageConnection(p.usage.provider, model: model, usage: usage)
            }
            .font(.system(size: 12)).foregroundStyle(Theme.quietAccent)
            .accessibilityLabel(Text("\(UsageText.providerName(p.usage.provider)), \(displayedName(p)), \(L10n.t(.uiConnectUsage))"))
        } else if let remedy = UsageSignInRemedy.of(p.usage) {
            // A sign-in to renew is a step to take, not a sentence to read: the button carries it
            // out in Terminal, and the command is here to copy for whoever would rather type it.
            UsageSignInRemedyView(remedy: remedy, provider: p.usage.provider,
                                  subject: "\(UsageText.providerName(p.usage.provider)), \(displayedName(p))",
                                  usage: usage)
        } else if let reason = UsageText.reason(for: p.usage, now: now) {
            reasonLine(reason, for: p.usage, now: now)
        }
        // The numbers below are an earlier read's: when each was, and why the later one has none
        // where the line above does not say it.
        if let lastTry = UsageText.lastTry(p.usage, now: now, language: L10n.language) {
            Text(wrapping: lastTry).font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(UsageRowIdentity.rows(p.usage.windows, among: p.usage.windows)) { row in
            UsageBarRow(usage: p.usage, window: row.window, settings: model, now: now,
                        stacked: true,
                        pace: usage.pace[UsagePriority.key(p.usage, row.window)],
                        held: usage.heldBarRole(p.usage, row.window))
        }
        // Only where nothing above has said why there are no numbers.
        if p.usage.windows.isEmpty && !savedApp && UsageText.reason(for: p.usage) == nil
            && !UsageCollection.canConnect(p.usage, enabledProviders: model.enabledUsageProviders) {
            Text(L10n.t(.usageNoData)).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        // A count kept from an earlier read carries its age, like a last-known bar.
        if let resets = UsageText.resetCreditsLine(p.usage, now: now) {
            Label(resets.text, systemImage: "ticket").font(Theme.small).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(resets.lastKnown ? "\(L10n.t(.usageLastKnownA11y)), \(resets.text)" : resets.text)
        }
        if p.usage.provider == .cursor,
           let destination = URL(string: "https://cursor.com/dashboard/spending") {
            // The note explains the rows; without rows there is nothing for it to explain. The
            // dashboard stays one click away either way.
            if !p.usage.windows.isEmpty {
                Text(L10n.t(.usageCursorDashboardNote)).font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Link(L10n.t(.uiCursorDashboard), destination: destination)
                .font(.system(size: 12))
                .accessibilityLabel(Text("\(UsageText.providerName(p.usage.provider)), \(displayedName(p)), \(L10n.t(.uiCursorDashboard))"))
        }
        if p.usage.authentication == .apiKey {
            Text(L10n.t(.usageApiBillingNote)).font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        LabeledContent(L10n.t(.usageSourceLabel)) {
            Text([sourceDescription(p), p.usage.toolVersion].compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(.secondary)
        }.font(Theme.small)
        editor(for: p)
    }

    /// The list's reason, when the list gives it and in its two tones: a read that went wrong at full
    /// strength, an expected silence quietly.
    private func reasonLine(_ reason: String, for usage: AccountUsage, now: Date) -> some View {
        Text(reason).font(.system(size: 11))
            .foregroundStyle(usage.spokenState(now: now).readsAsFailure ? Theme.ink : Color.secondary)
    }

    /// "Codex · App · Pro Lite": provider, confirmed environment, plan — only what is known.
    private func providerLine(_ p: UsageAccountPresentation) -> String {
        let environment: String? = switch p.environment {
        case .cli: L10n.t(.usageEnvCLI)
        case .app: L10n.t(.usageEnvApp)
        case nil: nil
        }
        let plan = p.usage.authentication == .apiKey ? "API" : UsageText.planName(p.usage.plan)
        return [UsageText.providerName(p.usage.provider), environment, plan]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func sourceDescription(_ p: UsageAccountPresentation) -> String {
        if !usage.usages.contains(where: { $0.id == p.id }) {
            return L10n.t(.usageSavedSource, UsageText.providerName(p.usage.provider))
        }
        switch p.usage.provider {
        case .claude:
            return p.usage.accountRef.hasPrefix("app:")
                ? L10n.t(.usageClaudeProfileSource) : "Claude CLI /usage"
        case .codex: return "Codex app-server"
        case .grok: return "grok usage --json · HTTPS"
        case .antigravity: return "agy usage --json"
        default: return "HTTPS · \(UsageText.providerName(p.usage.provider))"
        }
    }

    /// A saved Claude account whose linked profile is signed out: the step to take is on screen.
    private func showsProfileRemedy(_ p: UsageAccountPresentation) -> Bool {
        guard !model.isDemo, p.usage.state == .unavailable(.noSignIn),
              let accountID = savedClaudeAccountID(p) else { return false }
        return model.claudeUsageProfiles.contains { $0.accountId == accountID }
    }

    /// The saved account the row belongs to. Read from the row's owner, not from the reading's
    /// own reference: the default CLI's reading stands for a saved account too.
    private func savedClaudeAccountID(_ p: UsageAccountPresentation) -> String? {
        guard case .claude(let id) = p.owner else { return nil }
        return id
    }

    private func connectProfile(for account: AccountStatus) {
        guard !model.isDemo else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        let suggested = SwitcherEnvironment.live().home
            .appendingPathComponent(".claude-instances", isDirectory: true)
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: suggested.path, isDirectory: &isDirectory),
           isDirectory.boolValue {
            panel.directoryURL = suggested
        }
        guard panel.runModal() == .OK, let selected = panel.url else { return }

        let environment = SwitcherEnvironment.live()
        guard let profile = ClaudeProfileDirectory.validate(path: selected.path, home: environment.home,
            excludedRoots: [environment.claudeUserData, environment.storeDir]),
              ClaudeProfileDirectory.matchesIdentity(at: profile, accountUuid: account.accountUuid,
                                                     orgUuid: account.orgUuid)
        else {
            showProfileAlert(title: L10n.t(.uiClaudeProfileInvalidTitle),
                             message: L10n.t(.uiClaudeProfileInvalidBody))
            return
        }
        guard !model.claudeUsageProfiles.contains(where: {
            $0.accountId != account.id && $0.profilePath == profile.path
        }) else {
            showProfileAlert(title: L10n.t(.uiClaudeProfileInvalidTitle),
                             message: L10n.t(.uiClaudeProfileConflict))
            return
        }

        let consent = NSAlert()
        consent.messageText = L10n.t(.uiClaudeProfileConsentTitle)
        consent.informativeText = L10n.t(.uiClaudeProfileConsentBody)
        consent.addButton(withTitle: L10n.t(.uiConnectUsageEnable))
        consent.addButton(withTitle: L10n.t(.uiCancel))
        NSApp.activate()
        guard consent.runModal() == .alertFirstButtonReturn else { return }

        let binding = ClaudeProfileBinding(accountId: account.id, accountUuid: account.accountUuid,
                                           orgUuid: account.orgUuid, profilePath: profile.path)
        let bindings = model.claudeUsageProfiles.filter { $0.accountId != account.id } + [binding]
        if model.setClaudeUsageProfiles(bindings) {
            usage.applyClaudeProfiles(model.claudeUsageProfiles)
        }
    }

    private func disconnectProfile(_ accountID: String) {
        let bindings = model.claudeUsageProfiles.filter { $0.accountId != accountID }
        if model.setClaudeUsageProfiles(bindings) {
            usage.applyClaudeProfiles(model.claudeUsageProfiles)
        }
    }

    private func showProfileAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: L10n.t(.uiClose))
        NSApp.activate()
        alert.runModal()
    }

    /// The name as displayed: masked when it is an email shape and hiding is on.
    private func displayedName(_ p: UsageAccountPresentation) -> String {
        !model.showEmails && p.name.contains("@") ? Privacy.maskEmails(in: p.name) : p.name
    }

    private func customName(of p: UsageAccountPresentation) -> String? {
        switch p.owner {
        case .claude(let id): model.status?.accounts.first { $0.id == id }?.customName
        case .codex(let id): codex.status?.accounts.first { $0.id == id }?.customName
        case nil: nil
        }
    }

    private func defaultName(of p: UsageAccountPresentation) -> String {
        switch p.owner {
        case .claude(let id): model.status?.accounts.first { $0.id == id }?.defaultName ?? p.name
        case .codex(let id): codex.status?.accounts.first { $0.id == id }?.defaultName ?? p.name
        case nil: p.name
        }
    }

    @ViewBuilder private func editor(for p: UsageAccountPresentation) -> some View {
        if p.owner != nil {
            Divider()
            if !editing {
                Button(L10n.t(.usageRename)) {
                    draft = UsageNameDraft(currentName: p.name,
                                           customName: customName(of: p),
                                           defaultName: defaultName(of: p),
                                           showEmails: model.showEmails)
                    saveError = nil
                    editing = true
                }.font(.system(size: 12)).disabled(model.isBusy || codex.isBusy)
            } else if let d = draft {
                TextField(d.placeholder ?? L10n.t(.usageNameField), text: Binding(
                    get: { draft?.text ?? "" }, set: { draft?.edit($0) }))
                    .textFieldStyle(.roundedBorder).disabled(busy)
                    .accessibilityLabel(L10n.t(.usageNameField))
                if let saveError {
                    UsageNote(text: saveError, tone: .failure)
                }
            }
        } else {
            Text(L10n.t(.usageUnregisteredName)).font(Theme.small)
                .foregroundStyle(.secondary)
        }
    }

    private func save(_ owner: UsageAccountPresentation.Owner, _ d: UsageNameDraft) {
        busy = true; saveError = nil
        Task {
            do {
                let value = try d.saveValue()
                switch owner {
                case .claude(let id): try await model.renameDisplayName(id, to: value)
                case .codex(let id): try await codex.renameDisplayName(id, to: value)
                }
                await MainActor.run { busy = false; editing = false; draft = nil }
            } catch {
                await MainActor.run {
                    busy = false
                    saveError = (error as? SwitcherError)?.description ?? error.localizedDescription
                }
            }
        }
    }
}

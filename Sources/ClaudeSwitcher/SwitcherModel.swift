import AppKit
import Foundation
import ServiceManagement
import SwitcherCore

/// UI state. All Switcher work runs off the main thread; results are published on the main actor.
@MainActor
final class SwitcherModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case working(action: String)
        case awaitingLogin
    }

    struct Banner: Equatable {
        enum Kind { case success, error, info }
        let kind: Kind
        let text: String
    }

    @Published private(set) var status: SwitcherStatus?
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var steps: [SwitchStep] = []
    /// The running work is a switch: the one kind whose wait for Claude the user may cut short.
    private var forceQuitAllowed = false
    /// The user has already chosen to end Claude during this run.
    @Published private(set) var forceQuitChosen = false
    @Published var banner: Banner?
    @Published var pendingConfirmation: PendingAction?
    /// The account whose name is being edited, and the edited text (kept here so every window shows the same).
    @Published var renaming: AccountStatus?
    @Published var renameDraft = ""
    @Published var revealedEmails: Set<String> = []
    /// True until startup recovery has finished; actions stay disabled meanwhile.
    @Published private(set) var recovering = false
    /// The saved language choice; nil follows the system language.
    @Published private(set) var languageChoice: AppLanguage?
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published private(set) var menuBarShowsName = true
    /// Emails unmasked everywhere (rows, headers, menu bar), instead of masked until clicked.
    @Published private(set) var showEmails = false
    /// Usage windows the user pinned in the Priority view.
    @Published private(set) var usagePins: [String] = []
    /// Show the most constrained usage window in the menu bar instead of the account name.
    @Published private(set) var menuBarShowsUsage = true
    /// The usage window (`UsagePriority.key`) the menu bar shows; nil = automatic (least left).
    @Published private(set) var menuBarUsageKey: String?
    /// Cursor usage is opt-in: it reads Cursor's sign-in and calls Cursor's API.
    @Published private(set) var cursorUsageEnabled = false
    /// Consent grants for the four new consent-required providers (not Cursor's SSOT).
    @Published private(set) var usageConnections: Set<UsageProvider> = []
    /// Connections the user turned off in ⚙︎ › Usage Connections; their rows stay hidden.
    @Published private(set) var turnedOffUsageConnections: Set<UsageProvider> = []
    /// Granted only when Gemini was connected under the refresh-disclosing text.
    @Published private(set) var geminiTokenRefreshAllowed = false
    @Published private(set) var claudeUsageProfiles: [ClaudeProfileBinding] = []
    /// Appearance choice persisted in settings; system follows the OS live.
    @Published private(set) var appearanceChoice: AppAppearance = .system
    @Published private(set) var usageWarnPercent = 80
    @Published private(set) var usageAlertsEnabled = true
    @Published private(set) var suggestionMode: SuggestionMode = .balanced
    @Published private(set) var suggestionTask = 0.5
    @Published private(set) var suggestionQuietSignal = true
    /// The step of the "how to read the list" guide that is on screen; nil while it is not running.
    @Published private(set) var readingGuideStep: ReadingGuide.Step?
    /// The guide has been shown and ended: it starts by itself only until then.
    private var readingGuideSeen = true
    @Published private(set) var suggestionUrgentUntil: Date?
    @Published private(set) var apiBudgetAnthropic: APIBudget?
    @Published private(set) var apiBudgetOpenAI: APIBudget?
    @Published private(set) var apiBudgetGoogle: APIBudget?
    @Published private(set) var apiBudgetXAI: APIBudget?
    /// A pending "sign in to another account" run: remembers which saved account we
    /// signed out of so the UI can offer "back to it", and latches when a brand-new
    /// sign-in lands so its save offer survives later status polls.
    @Published private(set) var enrollment: EnrollmentContext?
    let isDemo: Bool

    struct EnrollmentContext: Equatable {
        /// `AccountStatus.id` of the account live when enroll started — nil if none was.
        let previousAccountID: String?
        /// Set once a sign-in that isn't the previous saved account shows up live.
        var detectedNewLogin = false
    }

    struct PendingAction: Identifiable, Equatable {
        enum Kind: Equatable { case switchTo(String, force: Bool), capture, enroll, remove(String) }
        let id = UUID()
        let kind: Kind
        let title: String
        let codeSessions: Int
        /// Requested through the app's URL scheme (possibly from a web page): Return must not confirm it.
        var fromURL = false
        /// Confirmation text for actions that don't restart Claude.
        var detail = ""
    }

    private let switcher: Switcher
    private var timer: Timer?
    private var refreshGeneration = 0
    private var statusReadsInFlight = 0

    init(switcher: Switcher = Switcher(), demo: SwitcherStatus? = nil, demoPhase: Phase = .idle,
         demoSteps: [SwitchStep] = [], demoBanner: Banner? = nil,
         demoEnrollment: EnrollmentContext? = nil) {
        self.switcher = switcher
        isDemo = demo != nil
        let settings = SwitcherSettings.load(env: switcher.env)
        languageChoice = settings.language
        // Demo screens always use the defaults, so screenshots stay masked whatever the real settings are.
        menuBarShowsName = demo == nil ? settings.effectiveMenuBarShowsName : true
        showEmails = demo == nil ? settings.effectiveShowEmails : false
        usagePins = demo == nil ? settings.effectiveUsagePins : []
        menuBarShowsUsage = demo == nil ? settings.effectiveMenuBarShowsUsage : true
        menuBarUsageKey = demo == nil ? settings.effectiveMenuBarUsageKey : nil
        // A flag saved under the older Cursor wording stays off until the dialog is accepted again.
        cursorUsageEnabled = demo == nil ? settings.enabledUsageProviders.contains(.cursor) : false
        usageConnections = demo == nil
            ? settings.enabledUsageProviders.subtracting([.cursor]) : []
        turnedOffUsageConnections = demo == nil ? settings.hiddenUsageProviders : []
        geminiTokenRefreshAllowed = demo == nil && settings.geminiTokenRefreshAllowed
        claudeUsageProfiles = demo == nil ? settings.effectiveClaudeUsageProfiles : []
        appearanceChoice = demo == nil ? settings.effectiveAppearance : .system
        usageWarnPercent = demo == nil ? settings.effectiveUsageWarnPercent : 80
        usageAlertsEnabled = demo == nil ? settings.effectiveUsageAlertsEnabled : true
        suggestionMode = demo == nil ? settings.effectiveSuggestionMode : .balanced
        suggestionTask = demo == nil ? settings.effectiveSuggestionTask : 0.5
        suggestionQuietSignal = demo == nil ? settings.effectiveSuggestionQuietSignal : true
        // Demo screens show the guide only when a screenshot asks for one of its steps.
        readingGuideSeen = demo == nil ? settings.effectiveReadingGuideSeen : true
        readingGuideStep = demo == nil ? nil : LaunchOptions.guideStep
        suggestionUrgentUntil = demo == nil ? settings.suggestionUrgentUntil : nil
        apiBudgetAnthropic = demo == nil ? settings.apiBudgetAnthropic : nil
        apiBudgetOpenAI = demo == nil ? settings.apiBudgetOpenAI : nil
        apiBudgetGoogle = demo == nil ? settings.apiBudgetGoogle : nil
        apiBudgetXAI = demo == nil ? settings.apiBudgetXAI : nil
        status = demo
        phase = demoPhase
        steps = demoSteps
        // Demo screens can show the way out of a long wait; pressing it starts nothing.
        forceQuitAllowed = demo != nil
        banner = demoBanner
        enrollment = demoEnrollment
        if demo == nil { expireSuggestionUrgentModeIfNeeded(now: Date()) }
        guard demo == nil else { return }
        recovering = true
        Task.detached(priority: .userInitiated) { [switcher] in
            let report = switcher.recoverIfNeeded()
            let s = switcher.status()
            // Notes that are also current status warnings are shown once, as warnings.
            let notes = report.filter { !s.warnings.contains($0) }
            await MainActor.run {
                if !notes.isEmpty { self.banner = Banner(kind: .info, text: notes.joined(separator: " · ")) }
                self.apply(s)
                self.recovering = false
            }
        }
        scheduleStatusPoll(visible: AppModel.anySurfaceVisible)
    }

    /// Poll cadence: 6 s while a window or the menu panel is visible, 30 s while all
    /// surfaces are closed; re-armed by `AppModel.noteSurface` (audit P3).
    func scheduleStatusPoll(visible: Bool) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: visible ? 6 : 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshIfIdle() }
        }
    }

    var isBusy: Bool {
        if recovering { return true }
        if case .working = phase { return true }
        return false
    }

    /// Moves the pending switch record aside (audit B-03): previous/ + journal into
    /// displaced/journal-<epoch>, nothing deleted. Refused while Claude runs.
    func setAsidePendingJournal() {
        do {
            let result = try switcher.setAsidePendingJournal()
            var text = L10n.t(.uiSetAsideJournalDone, result.destination.path)
            for note in result.restoreNotes { text += "\n" + note }
            banner = .init(kind: result.needsAttention ? .info : .success, text: text)
            refresh()
        } catch let e as SwitcherError {
            banner = .init(kind: .error, text: e.description)
        } catch {
            banner = .init(kind: .error, text: String(describing: error))
        }
    }

    func refreshIfIdle() {
        expireSuggestionUrgentModeIfNeeded(
            now: Date(), snapshot: AppModel.usage.suggestionUsageSnapshot())
        if case .working = phase { return }
        // A slow status read must not pile up behind the timer.
        guard statusReadsInFlight == 0 else { return }
        refresh()
    }

    func refresh() {
        guard !isDemo else { return }
        refreshGeneration += 1
        let generation = refreshGeneration
        let switcher = self.switcher
        statusReadsInFlight += 1
        Task.detached(priority: .userInitiated) {
            let s = switcher.status()
            await MainActor.run {
                self.statusReadsInFlight -= 1
                if generation == self.refreshGeneration { self.apply(s) }
            }
        }
    }

    private func setStatus(_ s: SwitcherStatus) {
        let oldAccountIds = status.map { Set($0.accounts.map(\.id)) }
        let newAccountIds = Set(s.accounts.map(\.id))
        status = s
        guard !isDemo else { return }
        if UsageRefreshPolicy.shouldRefreshAfterClaudeStatusChange(
            oldAccountIds: oldAccountIds,
            newAccountIds: newAccountIds,
            refreshedWithoutClaudeStatus: AppModel.usage.refreshedWithoutClaudeStatus,
            boundAccountIds: Set(claudeUsageProfiles.map(\.accountId))) {
            AppModel.usage.requestRefresh(asked: false)
        }
    }

    private func apply(_ s: SwitcherStatus) {
        setStatus(s)
        // Picks up an approval given in System Settings after the checkbox was ticked.
        if !isDemo { launchAtLogin = SMAppService.mainApp.status == .enabled }
        guard phase == .awaitingLogin, let enrollment else { return }
        switch EnrollmentGuide.state(status: s, previousAccountID: enrollment.previousAccountID) {
        case .waiting:
            break
        case .sameAccountReturned:
            // Back where we started — the enrollment is done, nothing new to save.
            if let active = s.activeAccount {
                banner = Banner(kind: .info, text: L10n.t(.uiEnrollSameAccount, Self.displayLabel(active)))
            }
            self.enrollment = nil
            phase = .idle
        case .knownAccount(let id):
            // Only a stale saved snapshot still needs a re-save offer.
            if let active = s.accounts.first(where: { $0.id == id }), active.snapshot != .ready {
                banner = Banner(kind: .info, text: L10n.t(.uiLoginDetected, Self.displayLabel(active)))
            }
            self.enrollment = nil
            phase = .idle
        case .newUnsaved:
            self.enrollment?.detectedNewLogin = true
            banner = Banner(kind: .info, text: L10n.t(.uiLoginDetectedNew))
        }
    }

    // MARK: - Actions

    func requestSwitch(_ account: AccountStatus) {
        request(.switchTo(account.id, force: false), title: L10n.t(.uiActionSwitchTo, Self.displayLabel(account)))
    }

    /// Switches started from a suggestion always show the dialog — a hint in the guide is
    /// not a shortcut past confirmation, even when no Code session is running.
    func requestConfirmedSwitch(_ account: AccountStatus) {
        request(.switchTo(account.id, force: false),
                title: L10n.t(.uiActionSwitchTo, Self.displayLabel(account)), alwaysConfirm: true)
    }

    /// Entry point for the `<scheme>://switch` URL; waits for the first status load if needed.
    func requestSwitch(id: String, force: Bool) {
        guard !isDemo else { return }
        Task { @MainActor in
            // A cold-launch link arrives before recovery/status; poll the shared policy for up to
            // 10 s so it lands in the confirmation dialog instead of being dropped (audit B-04).
            for _ in 0..<40 {
                let working = if case .working = phase { true } else { false }
                switch SwitchLinkPolicy.decide(
                    isDemo: isDemo, recovering: recovering, hasStatus: status != nil,
                    working: working, hasPending: pendingConfirmation != nil,
                    renaming: renaming != nil,
                    knownIDs: Set(status?.accounts.map(\.id) ?? []), id: id, force: force) {
                case .ignore: return
                case .busy:
                    banner = .init(kind: .info, text: L10n.t(.uiLinkBusy))
                    return
                case .wait:
                    try? await Task.sleep(for: .milliseconds(250))
                case .confirm(let id, let force):
                    // URL requests can originate from a web page, so they always need an explicit
                    // click; nothing from the URL is echoed into the UI beyond the stored label.
                    guard let account = status?.accounts.first(where: { $0.id == id }) else { return }
                    request(.switchTo(account.id, force: force),
                            title: L10n.t(force ? .uiActionReapply : .uiActionSwitchTo,
                                          Self.displayLabel(account)),
                            alwaysConfirm: true, fromURL: true)
                    return
                }
            }
            // Still not ready after 10 s: say so rather than dropping the link silently.
            banner = .init(kind: .info, text: L10n.t(.uiLinkBusy))
        }
    }

    func requestCapture() { request(.capture, title: L10n.t(.uiActionCapture)) }
    func requestEnroll() { request(.enroll, title: L10n.t(.uiActionEnroll)) }

    /// Saves the sign-in that just landed during a pending enrollment.
    func saveEnrollmentLogin() { requestCapture() }

    /// Switches back to the account that was live when the enrollment started —
    /// goes through the normal confirm path like any switch.
    func restoreEnrollment() {
        guard let id = enrollment?.previousAccountID,
              let account = status?.accounts.first(where: { $0.id == id }) else { return }
        requestSwitch(account)
    }

    /// Drops the pending enrollment without touching the live sign-in — whatever is
    /// on screen (login screen or an unsaved login) simply stays as it is.
    func dismissEnrollment() {
        guard enrollment != nil, !isBusy else { return }
        enrollment = nil
        if phase == .awaitingLogin { phase = .idle }
    }

    /// Deleting a saved sign-in can't be undone, so it is always confirmed.
    func requestRemove(_ account: AccountStatus) {
        guard !isBusy, !isDemo, !account.isActive, renaming == nil else { return }
        pendingConfirmation = Self.removeConfirmation(for: account)
    }

    static func removeConfirmation(for account: AccountStatus) -> PendingAction {
        let label = displayLabel(account)
        return PendingAction(kind: .remove(account.id), title: L10n.t(.uiActionRemove, label), codeSessions: 0,
                             detail: L10n.t(.uiRemoveSavedConfirm, label))
    }

    func requestRename(_ account: AccountStatus) {
        guard !isBusy, pendingConfirmation == nil, renaming == nil else { return }
        renameDraft = account.customName ?? ""
        renaming = account
    }

    /// Named only by the start of its id: nothing showed its email or display name.
    static func needsName(_ account: AccountStatus) -> Bool {
        account.customName == nil && account.email == nil && account.defaultName == String(account.accountUuid.prefix(8))
    }

    /// Saves the name off the main thread; a blank name goes back to the default one. Demo screens don't save.
    func rename(_ account: AccountStatus, to name: String) {
        renaming = nil
        guard !isDemo else { return }
        let switcher = self.switcher
        Task.detached(priority: .userInitiated) {
            let result = Result { try switcher.renameAccount(account.id, to: name) }
            let s = switcher.status()
            await MainActor.run {
                self.apply(s)
                if case .failure(let error) = result {
                    self.banner = Banner(kind: .error, text: (error as? SwitcherError)?.description ?? error.localizedDescription)
                }
            }
        }
    }

    private func request(_ kind: PendingAction.Kind, title: String, alwaysConfirm: Bool = false, fromURL: Bool = false) {
        guard !isBusy, !isDemo, renaming == nil else { return }
        let sessions = status?.claude.codeSessions ?? 0
        if alwaysConfirm || sessions > 0 || kind == .enroll {
            pendingConfirmation = PendingAction(kind: kind, title: title, codeSessions: sessions, fromURL: fromURL)
        } else {
            // Not confirmed: the core re-counts Code sessions and asks via .needsConfirmation if any appeared.
            perform(kind, title: title, confirmed: false)
        }
    }

    func confirm(_ action: PendingAction) {
        pendingConfirmation = nil
        guard !isDemo else { return }   // demo screens never reach the real switcher
        perform(action.kind, title: action.title, confirmed: true)
    }

    private func perform(_ kind: PendingAction.Kind, title: String, confirmed: Bool) {
        phase = .working(action: title)
        steps = []
        banner = nil
        // Remember who was live so an enroll can offer "back" and tell a same-account
        // return apart from a genuinely new sign-in.
        let previousAccountID = status?.activeAccount?.id
        let switcher = self.switcher
        // Names for result banners, resolved now (masked like the rows) instead of echoing raw emails.
        let names = Dictionary((status?.accounts ?? []).map { ($0.id, Self.displayLabel($0)) }, uniquingKeysWith: { a, _ in a })
        // Each step once: a wait that is said again every second stays one line (`SwitchProgress`).
        let report: @Sendable (SwitchStep) -> Void = { step in
            Task { @MainActor in
                // A choice belongs to the wait it was made in: the first step that is not a wait ends it.
                if !step.isWaitForClaude { self.forceQuitChosen = false }
                self.steps = SwitchProgress.noting(step, in: self.steps)
            }
        }
        if case .switchTo = kind { forceQuitAllowed = true } else { forceQuitAllowed = false }
        forceQuitChosen = false
        Task.detached(priority: .userInitiated) {
            let outcome: Result<String, Error>
            var unnamedCapture: String?
            do {
                switch kind {
                case .switchTo(let id, let force):
                    let r = try switcher.switchTo(id, confirmed: confirmed, force: force, progress: report)
                    let name = names[id] ?? r.to.email.map(Privacy.maskEmail) ?? r.to.accountUuid
                    var text = r.outcome == "already_active" ? L10n.t(.uiResultAlreadyActive, name)
                        : L10n.t(.uiResultSwitched, name, Int(r.durationSeconds))
                    if r.displacedPrevious != nil { text += " " + L10n.t(.uiResultDisplaced) }
                    for warning in r.warnings { text += " " + warning }
                    outcome = .success(text)
                case .capture:
                    let snap = try switcher.captureCurrent(confirmed: confirmed, progress: report)
                    if snap.manifest.identity.email == nil { unnamedCapture = snap.manifest.identity.key }
                    outcome = .success(L10n.t(.uiResultCaptured,
                                              snap.manifest.identity.email.map(Privacy.maskEmail) ?? L10n.t(.uiResultCurrentAccount)))
                case .enroll:
                    try switcher.beginEnrollment(confirmed: confirmed, progress: report)
                    outcome = .success(L10n.t(.uiResultEnrollReady))
                case .remove(let id):
                    try switcher.removeSaved(id)
                    await MainActor.run {
                        let keptBindings = self.claudeUsageProfiles.filter { $0.accountId != id }
                        if keptBindings.count != self.claudeUsageProfiles.count {
                            _ = self.setClaudeUsageProfiles(keptBindings)
                        }
                        let keptPins = self.usagePins.filter { !$0.contains(id) }
                        if keptPins.count != self.usagePins.count { self.setUsagePins(keptPins) }
                        if self.menuBarUsageKey?.contains(id) == true { self.setMenuBarUsageKey(nil) }
                    }
                    outcome = .success(L10n.t(.uiRemoveSavedDone, names[id] ?? id))
                }
            } catch {
                outcome = .failure(error)
            }
            let status = switcher.status()
            let askName = unnamedCapture
            await MainActor.run {
                self.setStatus(status)
                switch outcome {
                case .success(let text):
                    self.banner = Banner(kind: .success, text: text)
                    if case .enroll = kind {
                        self.phase = .awaitingLogin
                        self.enrollment = EnrollmentContext(previousAccountID: previousAccountID)
                    } else {
                        self.phase = .idle
                        // A completed capture or any switch resolves a pending enroll —
                        // the save it was waiting for happened, or the flow was left.
                        self.enrollment = nil
                    }
                    // Nothing showed this account's email: ask for a name right away instead of showing an id prefix.
                    if let askName, let row = status.accounts.first(where: { $0.id == askName }), Self.needsName(row),
                       self.pendingConfirmation == nil {
                        self.renameDraft = ""
                        self.renaming = row
                    }
                case .failure(SwitcherError.needsConfirmation(let n)):
                    // Sessions appeared since the last refresh: ask again with the fresh count.
                    self.phase = .idle
                    self.steps = []
                    self.pendingConfirmation = PendingAction(kind: kind, title: title, codeSessions: n)
                case .failure(let error):
                    self.banner = Banner(kind: .error, text: (error as? SwitcherError)?.description ?? error.localizedDescription)
                    self.phase = .idle
                }
            }
        }
    }

    // MARK: - A quit that will not finish

    /// A switch has been waiting for Claude to quit for a while: the user may end Claude
    /// themselves (`SwitchStep.offersForceQuit`). Offered once per wait.
    var offersForceQuit: Bool {
        isBusy && forceQuitAllowed && !forceQuitChosen && steps.last?.offersForceQuit == true
    }

    /// Asks, and on a yes ends Claude without waiting any longer. Cancel is the default answer:
    /// what Claude had open is lost, and the sign-in in use is not saved again.
    func confirmForceQuit() {
        guard offersForceQuit, !isDemo else { return }
        // The wait the question is about. The answer goes to that wait and to no other: Claude
        // may quit while the question stands, be started again by its updater, and be waited for anew.
        guard let wait = switcher.forceQuitWait else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.t(.uiForceQuitTitle)
        alert.informativeText = L10n.t(.uiForceQuitBody)
        alert.addButton(withTitle: L10n.t(.uiCancel))   // first = default (Cancel)
        alert.addButton(withTitle: L10n.t(.uiForceQuit))
        NSApp.activate()
        // Claude may have quit while the question stood: then there is nothing left to force.
        guard alert.runModal() == .alertSecondButtonReturn, offersForceQuit else { return }
        // Taken only while that wait still stands: the engine says whether it was.
        forceQuitChosen = switcher.requestForceQuit(wait: wait)
    }

    // MARK: - Settings

    var language: AppLanguage { languageChoice ?? AppLanguage.system() }

    /// A `--lang` launch override: shown without being saved.
    func previewLanguage(_ language: AppLanguage) {
        languageChoice = language
        L10n.language = language
    }

    /// Applies immediately; the demo screens change the language without saving it.
    func setLanguage(_ choice: AppLanguage?) {
        let before = languageChoice
        languageChoice = choice
        if !saveSettings({ $0.language = choice }) { languageChoice = before }
        L10n.language = language
        refreshIfIdle()   // status warnings are produced by the core in the current language
    }

    func setMenuBarShowsName(_ on: Bool) {
        let before = menuBarShowsName
        menuBarShowsName = on
        if !saveSettings({ $0.menuBarShowsName = on }) { menuBarShowsName = before }
    }

    /// Turning it either way also forgets the emails revealed one by one, so turning it off masks everything again.
    func setShowEmails(_ on: Bool) {
        let before = showEmails
        showEmails = on
        revealedEmails = []
        if !saveSettings({ $0.showEmails = on }) { showEmails = before }
    }

    func setUsagePins(_ pins: [String]) {
        let before = usagePins
        usagePins = pins
        if !saveSettings({ $0.usagePins = pins.isEmpty ? nil : pins }) { usagePins = before }
    }

    func setMenuBarShowsUsage(_ on: Bool) {
        let before = menuBarShowsUsage
        menuBarShowsUsage = on
        if !saveSettings({ $0.menuBarShowsUsage = on }) { menuBarShowsUsage = before }
    }

    /// nil (automatic) is stored as nil, so older settings files mean the same thing.
    func setMenuBarUsageKey(_ key: String?) {
        let before = menuBarUsageKey
        let next = key.flatMap { $0.isEmpty ? nil : $0 }
        menuBarUsageKey = next
        if !saveSettings({ $0.menuBarUsageKey = next }) { menuBarUsageKey = before }
    }

    /// system is stored as nil so old and new settings files both mean "follow macOS".
    func setAppearance(_ choice: AppAppearance) {
        let before = appearanceChoice
        appearanceChoice = choice
        if !saveSettings({ $0.appearance = choice == .system ? nil : choice.rawValue }) { appearanceChoice = before }
    }

    func setCursorUsageEnabled(_ on: Bool) {
        let before = cursorUsageEnabled
        cursorUsageEnabled = on
        // Rebuild usageConnections too so leftover extra entries from older
        // builds are dropped on the next save. Cursor's disclosure marker is stored there.
        if !saveSettings({
            $0.cursorUsageEnabled = on
            $0.usageConnections = SwitcherSettings.usageConnectionsValue(
                providers: self.enabledUsageProviders,
                geminiTokenRefresh: self.geminiTokenRefreshAllowed)
        }) { cursorUsageEnabled = before }
    }

    /// One entry point for any consent-required provider; Cursor delegates to its own
    /// SSOT. The setter performs no dialog — the caller asks first when turning on.
    func setUsageConnection(_ provider: UsageProvider, on: Bool) {
        guard provider.requiresConsent else { return }
        if on { setUsageConnectionHidden(provider, false) }   // turning it on shows its row again
        if provider == .cursor { setCursorUsageEnabled(on); return }
        let before = usageConnections
        if on { usageConnections.insert(provider) } else { usageConnections.remove(provider) }
        // Gemini's refresh disclosure is stored as an extra entry alongside `gemini`;
        // revoking removes both. It is not a UsageProvider rawValue, so it can never
        // enable a provider by itself.
        if !saveSettings({
            // The whole consent set, so another provider's toggle keeps Cursor's marker.
            $0.usageConnections = SwitcherSettings.usageConnectionsValue(
                providers: self.enabledUsageProviders,
                geminiTokenRefresh: provider == .gemini ? on : self.geminiTokenRefreshAllowed)
        }) { usageConnections = before } else if provider == .gemini {
            geminiTokenRefreshAllowed = on
        }
    }

    /// ⚙︎ › Usage Connections off: also takes the provider's row out of the usage list until it
    /// is turned on again. A provider never turned on keeps its Connect usage row.
    func turnOffUsageConnection(_ provider: UsageProvider) {
        setUsageConnection(provider, on: false)
        hideUsageConnection(provider)
    }

    /// The Connect usage row's Hide: the same mark as turning the connection off, for a tool
    /// that was never turned on (or was turned off before the mark existed).
    func hideUsageConnection(_ provider: UsageProvider) {
        guard provider.requiresConsent, !enabledUsageProviders.contains(provider) else { return }
        setUsageConnectionHidden(provider, true)
    }

    private func setUsageConnectionHidden(_ provider: UsageProvider, _ hidden: Bool) {
        let before = turnedOffUsageConnections
        if hidden { turnedOffUsageConnections.insert(provider) } else { turnedOffUsageConnections.remove(provider) }
        guard turnedOffUsageConnections != before else { return }
        let value = turnedOffUsageConnections.map(\.rawValue).sorted()
        if !saveSettings({ $0.turnedOffUsageConnections = value.isEmpty ? nil : value }) {
            turnedOffUsageConnections = before
        }
    }

    func setClaudeUsageProfiles(_ bindings: [ClaudeProfileBinding]) -> Bool {
        guard !isDemo,
              Set(bindings.map(\.accountId)).count == bindings.count,
              Set(bindings.map(\.profilePath)).count == bindings.count
        else { return false }
        let before = claudeUsageProfiles
        claudeUsageProfiles = bindings
        guard saveSettings({
            $0.claudeUsageProfiles = bindings.isEmpty ? nil : bindings
        }) else {
            claudeUsageProfiles = before
            return false
        }
        return true
    }

    /// Detail-window name editing: nil restores the default name. Reuses the
    /// existing locked rename paths; demo writes fixture copies only.
    @MainActor func renameDisplayName(_ id: String, to name: String?) async throws {
        guard !isBusy, pendingConfirmation == nil, renaming == nil else {
            throw SwitcherError.anotherSwitchInProgress
        }
        let normalized = try AccountNames.validated(name)
        guard name == nil || normalized != nil else {
            throw SwitcherError.invalidAccountName(maxLength: AccountNames.maxLength)
        }
        guard !isDemo else {
            // demo applies the same validation + duplicate policy on fixture copies
            guard let status, status.accounts.contains(where: { $0.id == id }) else {
                throw SwitcherError.unknownAccount(id)
            }
            if let name = normalized {
                let folded = SwitcherAccount.fold(name)
                let dup = status.accounts.contains {
                    $0.id != id && (SwitcherAccount.fold($0.label) == folded
                        || SwitcherAccount.fold($0.defaultName) == folded
                        || $0.email.map { SwitcherAccount.fold($0) } == folded)
                }
                if dup { throw SwitcherError.duplicateAccountName(name) }
            }
            setStatus(SwitcherStatus(
                claude: status.claude,
                accounts: status.accounts.map { a in
                    a.id == id
                        ? AccountStatus(id: a.id, label: normalized ?? a.defaultName,
                                        customName: normalized, defaultName: a.defaultName,
                                        email: a.email, accountUuid: a.accountUuid,
                                        orgUuid: a.orgUuid, isActive: a.isActive,
                                        snapshot: a.snapshot, capturedAt: a.capturedAt,
                                        sessionExpiresAt: a.sessionExpiresAt)
                        : a
                },
                relaunchers: status.relaunchers,
                suspendedRelaunchers: status.suspendedRelaunchers,
                originalBackup: status.originalBackup,
                pendingJournal: status.pendingJournal,
                nativeMultiAccount: status.nativeMultiAccount,
                warnings: status.warnings))
            return
        }
        let switcher = self.switcher
        let previousPhase = phase
        phase = .working(action: L10n.t(.usageRename))
        refreshGeneration += 1
        defer { phase = previousPhase }
        let renamedStatus = try await Task.detached {
            try switcher.renameAccount(id, to: normalized)
            return switcher.status()
        }.value
        setStatus(renamedStatus)
    }

    /// Memory-only binding seed for fixtures — never persisted, never a real read.
    func seedDemoClaudeBindings(_ bindings: [ClaudeProfileBinding]) {
        guard isDemo else { return }
        claudeUsageProfiles = bindings
    }

    /// Fixture-only: mark the providers a demo fixture shows as connected, in
    /// memory only — no saveSettings, no real collector. Lets the consent toggles
    /// simulate revocation/restoration against the original fixture rows.
    func seedDemoConnections(_ providers: Set<UsageProvider>) {
        guard isDemo else { return }
        if providers.contains(.cursor) { cursorUsageEnabled = true }
        usageConnections.formUnion(providers.filter { $0.requiresConsent && $0 != .cursor })
    }

    /// The effective consent set the usage model reads.
    var enabledUsageProviders: Set<UsageProvider> {
        var out = usageConnections
        if cursorUsageEnabled { out.insert(.cursor) }
        return out
    }

    /// Providers whose rows the usage list leaves out: turned off and not turned on since.
    var hiddenUsageProviders: Set<UsageProvider> {
        turnedOffUsageConnections.subtracting(enabledUsageProviders)
    }

    func setUsageWarnPercent(_ percent: Int) {
        let before = usageWarnPercent
        usageWarnPercent = percent
        if !saveSettings({ $0.usageWarnPercent = percent }) { usageWarnPercent = before }
    }

    func setSuggestionMode(_ mode: SuggestionMode, urgentUntil: Date? = nil,
                           snapshot: [SuggestionUsageSnapshot] = []) {
        let beforeMode = suggestionMode
        let beforeUntil = suggestionUrgentUntil
        suggestionMode = mode
        suggestionUrgentUntil = mode == .urgent
            ? urgentUntil ?? SuggestionMode.urgentExpiry(usages: [], now: Date()) : nil
        if !saveSettings({
            $0.suggestionMode = self.suggestionMode
            $0.suggestionUrgentUntil = self.suggestionUrgentUntil
        }) {
            suggestionMode = beforeMode
            suggestionUrgentUntil = beforeUntil
        } else if !isDemo, beforeMode != mode {
            suggestionStore().recordEventAfterSettingsSave(
                .modeChanged(from: beforeMode, to: mode, snapshot: snapshot, at: Date()),
                succeeded: true)
        }
    }

    func setSuggestionTask(_ task: Double, snapshot: [SuggestionUsageSnapshot] = []) {
        guard task.isFinite else { return }
        let before = suggestionTask
        suggestionTask = min(max(task, 0), 1)
        if !saveSettings({ $0.suggestionTask = self.suggestionTask }) {
            suggestionTask = before
        } else if !isDemo, before != suggestionTask {
            suggestionStore().recordEventAfterSettingsSave(
                .taskChanged(from: before, to: suggestionTask, source: .declared,
                             snapshot: snapshot, at: Date()), succeeded: true)
        }
    }

    private func suggestionStore() -> SuggestionStateStore {
        SuggestionStateStore(env: switcher.env, fs: switcher.fs)
    }

    // MARK: - How to read the list

    /// Starts the guide the first time the menu is opened. Once it has been ended it never starts
    /// by itself again.
    func startReadingGuideIfUnseen() {
        guard !readingGuideSeen, readingGuideStep == nil else { return }
        readingGuideStep = .row
    }

    /// Starts the guide again, from the page that explains the same things at once.
    func restartReadingGuide() {
        readingGuideStep = .row
    }

    /// The next step; after the last one the guide ends.
    func advanceReadingGuide() {
        guard let step = readingGuideStep else { return }
        if let next = step.next { readingGuideStep = next } else { endReadingGuide() }
    }

    func stepBackInReadingGuide() {
        guard let previous = readingGuideStep?.previous else { return }
        readingGuideStep = previous
    }

    /// Ends the guide — skipped or finished, it has been shown — and remembers that.
    func endReadingGuide() {
        readingGuideStep = nil
        guard !readingGuideSeen else { return }
        readingGuideSeen = true
        // If saving fails the guide shows once more on the next launch: no harm, and the alert has said why.
        _ = saveSettings { $0.readingGuideSeen = true }
    }

    func setSuggestionQuietSignal(_ enabled: Bool) {
        let before = suggestionQuietSignal
        suggestionQuietSignal = enabled
        if !saveSettings({ $0.suggestionQuietSignal = enabled }) {
            suggestionQuietSignal = before
        }
    }

    func apiBudget(for vendor: APIVendor) -> APIBudget? {
        switch vendor {
        case .anthropic: apiBudgetAnthropic
        case .openai: apiBudgetOpenAI
        case .google: apiBudgetGoogle
        case .xai: apiBudgetXAI
        }
    }

    func setAPIBudget(_ budget: APIBudget?, for vendor: APIVendor) {
        let before = apiBudget(for: vendor)
        assignAPIBudget(budget, to: vendor)
        let saved = saveSettings { settings in
            switch vendor {
            case .anthropic: settings.apiBudgetAnthropic = budget
            case .openai: settings.apiBudgetOpenAI = budget
            case .google: settings.apiBudgetGoogle = budget
            case .xai: settings.apiBudgetXAI = budget
            }
        }
        if !saved { assignAPIBudget(before, to: vendor) }
    }

    private func assignAPIBudget(_ budget: APIBudget?, to vendor: APIVendor) {
        switch vendor {
        case .anthropic: apiBudgetAnthropic = budget
        case .openai: apiBudgetOpenAI = budget
        case .google: apiBudgetGoogle = budget
        case .xai: apiBudgetXAI = budget
        }
    }

    func effectiveSuggestionMode(now: Date) -> SuggestionMode {
        SuggestionMode.effectiveMode(suggestionMode, urgentUntil: suggestionUrgentUntil, now: now)
    }

    private func expireSuggestionUrgentModeIfNeeded(now: Date,
                                                    snapshot: [SuggestionUsageSnapshot] = []) {
        guard suggestionMode == .urgent,
              SuggestionMode.urgentHasExpired(until: suggestionUrgentUntil, now: now)
        else { return }
        let before = suggestionMode
        suggestionMode = .balanced
        suggestionUrgentUntil = nil
        guard saveSettings({
            $0.suggestionMode = .balanced
            $0.suggestionUrgentUntil = nil
        }) else { return }
        if !isDemo, before != .balanced {
            suggestionStore().recordEventAfterSettingsSave(
                .modeChanged(from: before, to: .balanced, snapshot: snapshot, at: now),
                succeeded: true)
        }
    }

    func setUsageAlertsEnabled(_ on: Bool) {
        let before = usageAlertsEnabled
        usageAlertsEnabled = on
        if !saveSettings({ $0.usageAlertsEnabled = on }) { usageAlertsEnabled = before }
    }

    /// Whether an email (by row id) is shown unmasked.
    func isRevealed(_ id: String) -> Bool { showEmails || revealedEmails.contains(id) }

    /// Changes only the given settings; the others are kept. Demo screens never save. A failure is shown in an alert
    /// (it can come from either tab) and the caller puts the old value back.
    private func saveSettings(_ change: (inout SwitcherSettings) -> Void) -> Bool {
        guard !isDemo else { return true }
        do {
            try SwitcherSettings.update(env: switcher.env, fs: switcher.fs) { change(&$0) }
            return true
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L10n.t(.uiSettings)
            alert.informativeText = (error as? SwitcherError)?.description ?? error.localizedDescription
            NSApp.activate()
            alert.runModal()
            return false
        }
    }

    /// This app's data folder (saved sign-ins, names, settings).
    var dataFolder: URL { switcher.env.storeDir }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard !isDemo else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
                // The login-launch fallback in AppDelegate only trusts logins that happen after this.
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.launchAtLoginEnabledAtKey)
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L10n.t(.uiLaunchAtLoginFailed, error.localizedDescription)
            NSApp.activate()
            alert.runModal()
        }
        if enabled, SMAppService.mainApp.status == .requiresApproval {
            // Registered but blocked in System Settings: say so instead of letting the checkbox snap back silently.
            banner = Banner(kind: .info, text: L10n.t(.uiLaunchAtLoginApproval, ProductInfo.name))
            SMAppService.openSystemSettingsLoginItems()
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Short menu bar title for the active account; emails are masked (the bar is visible when sharing screens)
    /// unless the user chose to always show them.
    var menuBarTitle: String? {
        MenuBarTitle.make(label: status?.activeAccount?.label, showsName: menuBarShowsName, showEmails: showEmails)
    }
    static let launchAtLoginEnabledAtKey = "launchAtLoginEnabledAt"
    /// Key in `revealedEmails` for the header's email.
    static let headerEmailID = "header"

    /// The name shown for an account: its label, with emails masked (an account without a custom name is
    /// named by its email, and a custom name may contain one).
    static func displayLabel(_ account: AccountStatus) -> String { displayName(account.label) }

    /// A name with any email in it masked (for labels that may contain one).
    nonisolated static func displayName(_ label: String) -> String { Privacy.maskEmails(in: label) }

    func toggleEmail(_ id: String) {
        guard !showEmails else { return }   // everything is shown already
        if revealedEmails.contains(id) { revealedEmails.remove(id) } else { revealedEmails.insert(id) }
    }
}
